import Foundation
import UIKit
import AtlasKit

/// The result of one unlock or set-up try: whether it worked and the one line to show.
struct UnlockOutcome {
    var ok: Bool
    var text: String
    /// The owner cancelled: say nothing loud, no error buzz.
    var quiet = false
    var needsSetup = false
    /// Set-up worked but the laptop still needs its one admin step.
    var needsLaptopStep = false
}

/// The unlock and set-up flows of CONTRACT section 10. Nothing here logs; no key, signature or code is printed.
@MainActor
enum LaptopUnlockFlow {
    static let invalidatedText = "Your Face ID changed. Set up unlocking again."

    /// unlock.begin {away:false} -> Face ID -> unlock.finish {credential}.
    static func unlock(link: PhoneLink) async -> UnlockOutcome {
        guard PhoneDeviceKey.available else {
            return UnlockOutcome(ok: false, text: "Face ID unlock needs a real iPhone, not the Simulator.")
        }
        guard let record = PhoneDeviceKey.load() else {
            return UnlockOutcome(ok: false, text: "Set up Face ID unlock first.", needsSetup: true)
        }
        do {
            let begin = try await AtlasAPI.unlockBegin(link, away: false)
            if JSON.bool(begin["ok"]) != true {
                return UnlockOutcome(ok: false, text: LaptopWords.reply(begin))
            }
            guard let options = JSON.dict(begin["options"]),
                  let challenge = JSON.string(options["challenge"]),
                  let rpId = JSON.string(options["rpId"]) else {
                return UnlockOutcome(ok: false, text: "That didn't work.")
            }
            let allowed = JSON.dicts(options["allowCredentials"])
            if !allowed.isEmpty {
                let mine = DeviceKeyMath.base64url(record.credentialId)
                let known = allowed.contains { JSON.string($0["id"]) == mine }
                if !known {
                    return UnlockOutcome(ok: false, text: "Your laptop doesn't know this iPhone. Set up unlocking again.", needsSetup: true)
                }
            }
            let counter = PhoneDeviceKey.nextCounter()
            let clientData = DeviceKeyMath.clientDataJSON(challenge: challenge, rpId: rpId)
            let authData = DeviceKeyMath.authenticatorData(rpId: rpId, counter: counter)
            // The key signs authenticatorData || sha256(clientDataJSON); CryptoKit hashes that once with SHA-256.
            let toSign = DeviceKeyMath.signedBytes(authData: authData, clientData: clientData)
            let der = try await PhoneDeviceKey.sign(toSign, reason: "Unlock your laptop")
            let credential = DeviceKeyMath.assertion(credentialId: record.credentialId, clientData: clientData,
                                                     authData: authData, derSignature: der)
            let fin = try await AtlasAPI.unlockFinish(link, credential: credential)
            let unlocked = JSON.bool(fin["unlocked"]) ?? true
            if JSON.bool(fin["ok"]) == true && unlocked {
                return UnlockOutcome(ok: true, text: "Unlocked. Your laptop is ready.")
            }
            return UnlockOutcome(ok: false, text: LaptopWords.reply(fin))
        } catch let e as DeviceKeyError {
            return outcome(for: e)
        } catch {
            return UnlockOutcome(ok: false, text: LaptopWords.error(error))
        }
    }

    /// devicekey.begin -> make the key -> Face ID -> devicekey.finish. `onCode` gets the six digits ("123 456") once
    /// the laptop is waiting for its owner to press OK.
    static func setUp(link: PhoneLink, deviceName: String, onCode: @escaping (String) -> Void) async -> UnlockOutcome {
        guard PhoneDeviceKey.available else {
            return UnlockOutcome(ok: false, text: "Face ID unlock needs a real iPhone, not the Simulator.")
        }
        var created = false
        var registered = false
        defer {
            if created && !registered { PhoneDeviceKey.delete() }
        }
        do {
            let begin = try await AtlasAPI.devicekeyBegin(link)
            guard let challengeBytes = DeviceKeyMath.fromBase64url(begin.challenge) else {
                return UnlockOutcome(ok: false, text: "That didn't work.")
            }
            let made = try PhoneDeviceKey.create()
            created = true
            // Registration signs the raw challenge bytes (not their text).
            let der = try await PhoneDeviceKey.sign(challengeBytes, reason: "Set up Face ID unlock for your laptop")
            let raw = [UInt8](made.publicRaw)
            guard raw.count == 64 else { return UnlockOutcome(ok: false, text: "That didn't work.") }
            let x = Data(raw[0..<32])
            let y = Data(raw[32..<64])
            onCode(DeviceKeyMath.spaced(DeviceKeyMath.code(credentialId: made.record.credentialId)))
            // The laptop answers only after its owner presses OK there (up to 90 s); devicekeyFinish waits 100 s.
            let fin = try await AtlasAPI.devicekeyFinish(link,
                                                         credentialId: DeviceKeyMath.base64url(made.record.credentialId),
                                                         x: DeviceKeyMath.base64url(x),
                                                         y: DeviceKeyMath.base64url(y),
                                                         signature: DeviceKeyMath.base64url(der),
                                                         name: String(deviceName.prefix(40)),
                                                         platform: "ios",
                                                         challenge: begin.challenge)
            if JSON.bool(fin["ok"]) != true {
                return UnlockOutcome(ok: false, text: LaptopWords.reply(fin))
            }
            registered = true
            var installed = true
            if let status = try? await AtlasAPI.unlockStatus(link) { installed = status.keyInstalled }
            if installed {
                return UnlockOutcome(ok: true, text: "Face ID unlock is set up.")
            }
            return UnlockOutcome(ok: true,
                                 text: "Face ID unlock is set up. One more step on the laptop: run the Atlas key update as admin.",
                                 needsLaptopStep: true)
        } catch let e as DeviceKeyError {
            return outcome(for: e)
        } catch {
            return UnlockOutcome(ok: false, text: LaptopWords.error(error))
        }
    }

    private static func outcome(for e: DeviceKeyError) -> UnlockOutcome {
        switch e {
        case .unavailable:
            return UnlockOutcome(ok: false, text: "Face ID unlock needs a real iPhone, not the Simulator.")
        case .invalidated:
            PhoneDeviceKey.delete()
            return UnlockOutcome(ok: false, text: invalidatedText, needsSetup: true)
        case .cancelled:
            return UnlockOutcome(ok: false, text: "Cancelled.", quiet: true)
        case .failed(let m):
            return UnlockOutcome(ok: false, text: m)
        }
    }
}
