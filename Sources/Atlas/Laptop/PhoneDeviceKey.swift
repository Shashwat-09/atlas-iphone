import Foundation
import Security
import CryptoKit
import LocalAuthentication
import AtlasKit

/// Why the device key could not be used.
enum DeviceKeyError: Error {
    /// No Secure Enclave (the Simulator).
    case unavailable
    /// The owner added or removed a face: the key is gone for good.
    case invalidated
    /// The owner cancelled the Face ID prompt.
    case cancelled
    case failed(String)
}

/// What is kept in the Keychain for the device key. The key itself never leaves the Secure Enclave: `keyData` is only
/// the Enclave's sealed handle to it.
struct DeviceKeyRecord {
    var credentialId: Data
    var keyData: Data
    var counter: UInt32
    /// Face ID's enrolled-faces state when the key was made (nil if it could not be read). A different state later
    /// means the key (biometryCurrentSet) can never sign again.
    var bioState: Data? = nil
}

/// The phone's device key for unlocking the laptop with Face ID (CONTRACT section 10): a P-256 key made in the
/// Secure Enclave that signs only after Face ID (biometryCurrentSet, this device only). Nothing here logs.
enum PhoneDeviceKey {
    static let service = "atlas.devicekey"
    private static let account = "key"

    static var available: Bool {
        return SecureEnclave.isAvailable
    }

    // MARK: Keychain

    private static func baseQuery() -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func load() -> DeviceKeyRecord? {
        var q = baseQuery()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        guard let obj = JSON.parse(data),
              let credText = JSON.string(obj["cred"]), let cred = DeviceKeyMath.fromBase64url(credText),
              let keyText = JSON.string(obj["key"]), let key = DeviceKeyMath.fromBase64url(keyText) else { return nil }
        let counter = UInt32(clamping: max(0, JSON.int(obj["counter"]) ?? 0))
        let bio = JSON.string(obj["bio"]).flatMap { DeviceKeyMath.fromBase64url($0) }
        return DeviceKeyRecord(credentialId: cred, keyData: key, counter: counter, bioState: bio)
    }

    static func exists() -> Bool {
        return load() != nil
    }

    @discardableResult
    private static func save(_ r: DeviceKeyRecord) -> Bool {
        var body: [String: Any] = [
            "cred": DeviceKeyMath.base64url(r.credentialId),
            "key": DeviceKeyMath.base64url(r.keyData),
            "counter": Int(r.counter),
        ]
        if let b = r.bioState { body["bio"] = DeviceKeyMath.base64url(b) }
        guard let data = JSON.encode(body) else { return false }
        SecItemDelete(baseQuery() as CFDictionary)
        var add = baseQuery()
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        SecItemDelete(baseQuery() as CFDictionary)
    }

    /// The counter for the next unlock: 1, 2, 3 ... kept with the key (it only goes up).
    static func nextCounter() -> UInt32 {
        guard var r = load() else { return 1 }
        r.counter = r.counter &+ 1
        save(r)
        return r.counter
    }

    // MARK: Making the key

    /// Makes a new key (replacing any old one) with a new random credential id. Returns the record and the public
    /// point as 64 bytes (x then y).
    static func create() throws -> (record: DeviceKeyRecord, publicRaw: Data) {
        guard SecureEnclave.isAvailable else { throw DeviceKeyError.unavailable }
        delete()
        var cfError: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            [.privateKeyUsage, .biometryCurrentSet],
            &cfError
        ) else {
            throw DeviceKeyError.failed("Face ID isn't set up on this iPhone.")
        }
        let key: SecureEnclave.P256.Signing.PrivateKey
        do {
            key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
        } catch {
            throw DeviceKeyError.failed("Face ID isn't set up on this iPhone.")
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw DeviceKeyError.failed("That didn't work.")
        }
        let record = DeviceKeyRecord(credentialId: Data(bytes), keyData: key.dataRepresentation, counter: 0,
                                     bioState: biometryState())
        guard save(record) else { throw DeviceKeyError.failed("That didn't work.") }
        return (record, key.publicKey.rawRepresentation)
    }

    /// Face ID's enrolled-faces state now, or nil when Face ID can't be used (not set up, locked out).
    private static func biometryState() -> Data? {
        let context = LAContext()
        var err: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else { return nil }
        return context.evaluatedPolicyDomainState
    }

    // MARK: Signing (shows Face ID)

    /// ECDSA P-256 SHA-256 over `data`, as DER. Blocks while Face ID is shown: call it through `sign`.
    private static func signNow(_ data: Data, reason: String) throws -> Data {
        guard SecureEnclave.isAvailable else { throw DeviceKeyError.unavailable }
        guard let record = load() else { throw DeviceKeyError.invalidated }
        // A face was added or removed since the key was made: biometryCurrentSet means it can never sign again.
        if let then = record.bioState, let now = biometryState(), then != now { throw DeviceKeyError.invalidated }
        let context = LAContext()
        context.localizedReason = reason
        let key: SecureEnclave.P256.Signing.PrivateKey
        do {
            key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: record.keyData, authenticationContext: context)
        } catch {
            throw DeviceKeyError.invalidated
        }
        do {
            let signature = try key.signature(for: data)
            return signature.derRepresentation
        } catch {
            throw classify(error)
        }
    }

    /// Signs off the main thread so the Face ID prompt does not freeze the page. A GCD thread waits for Face ID, not
    /// one of Swift concurrency's few shared threads.
    static func sign(_ data: Data, reason: String) async throws -> Data {
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    cont.resume(returning: try signNow(data, reason: reason))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    static func classify(_ error: Error) -> DeviceKeyError {
        let ns = error as NSError
        if ns.domain == LAError.errorDomain {
            switch LAError.Code(rawValue: ns.code) {
            case .some(.userCancel), .some(.systemCancel), .some(.appCancel), .some(.userFallback):
                return .cancelled
            case .some(.biometryLockout):
                return .failed("Face ID is locked. Unlock the iPhone with its passcode, then try again.")
            case .some(.biometryNotAvailable), .some(.biometryNotEnrolled):
                return .failed("Face ID isn't set up on this iPhone.")
            case .some(.authenticationFailed):
                return .failed("Face ID didn't recognise you. Try again.")
            default:
                return .failed("That didn't work.")
            }
        }
        // errSecUserCanceled -128; errSecAuthFailed -25293 is a face that wasn't recognised (the key is still good, so
        // it must not be deleted); errSecItemNotFound -25300 is a key that is gone.
        if let ck = error as? CryptoKitError, case .underlyingCoreCryptoError(let status) = ck {
            if status == -128 { return .cancelled }
            if status == -25293 { return .failed("Face ID didn't recognise you. Try again.") }
            if status == -25300 { return .invalidated }
        }
        if ns.domain == NSOSStatusErrorDomain {
            if ns.code == -128 { return .cancelled }
            if ns.code == -25293 { return .failed("Face ID didn't recognise you. Try again.") }
            if ns.code == -25300 { return .invalidated }
        }
        // The Secure Enclave answers through CryptoTokenKit: -4 cancelled by the user, -5 authentication failed,
        // -6 the key object is gone.
        if ns.domain == "CryptoTokenKit" {
            if ns.code == -4 { return .cancelled }
            if ns.code == -5 { return .failed("Face ID didn't recognise you. Try again.") }
            if ns.code == -6 { return .invalidated }
        }
        if let inner = ns.userInfo[NSUnderlyingErrorKey] as? NSError, inner !== ns {
            return classify(inner)
        }
        return .failed("That didn't work.")
    }
}
