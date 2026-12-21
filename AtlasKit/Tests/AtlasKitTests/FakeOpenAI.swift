import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AtlasKit

/// A made-up RSA key (made with openssl for these tests, its private half thrown away) and one ID token it signed for
/// Sam: iss https://auth.openai.com, aud oaiapp_test1, sub user-sam, nonce nonce-1, exp 1790003600.
enum MadeUpKey {
    static let modulus = "rPXFFSMzlEAhRWd8iamJWAkN_tQBGVP7ZzPrgL9MaIw3ocK69J0MFfYzAXkV7MQO3PWHhH56VhA745wjWsapTrQmgW_6QIVsQGCi"
        + "MG4rk4VWP2Tls7ADhYlHQJLi11EC-v0T8gOaMMg-CkbwY9dPmhLlzGV9NjMBI_BPCgMioLsWxkcXdBXjHWGSqBhQvwPPZkmI-FcJ"
        + "Waj34jqioGvurlUXEGlnOh_w49OertOCIhA7SeIBWB_OvqpvYsXcf1dxtbg6oDMb2Ppi2kf-AiIUwpZg314hYlWB5cUHq6Xr6kq0"
        + "CDcgVqCvPH3e1zkd347D7svIGqbfbPgih9ozWpMhNQ"
    /// The public key as openssl writes it (PKCS#1, DER).
    static let derBase64 = "MIIBCgKCAQEArPXFFSMzlEAhRWd8iamJWAkN/tQBGVP7ZzPrgL9MaIw3ocK69J0MFfYzAXkV7MQO3PWHhH56VhA745wjWsapTrQm"
        + "gW/6QIVsQGCiMG4rk4VWP2Tls7ADhYlHQJLi11EC+v0T8gOaMMg+CkbwY9dPmhLlzGV9NjMBI/BPCgMioLsWxkcXdBXjHWGSqBhQ"
        + "vwPPZkmI+FcJWaj34jqioGvurlUXEGlnOh/w49OertOCIhA7SeIBWB/OvqpvYsXcf1dxtbg6oDMb2Ppi2kf+AiIUwpZg314hYlWB"
        + "5cUHq6Xr6kq0CDcgVqCvPH3e1zkd347D7svIGqbfbPgih9ozWpMhNQIDAQAB"
    static let token = "eyJhbGciOiJSUzI1NiIsImtpZCI6InRlc3QtMSIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJodHRwczovL2F1dGgub3BlbmFpLmNvbSI"
        + "sImF1ZCI6Im9haWFwcF90ZXN0MSIsInN1YiI6InVzZXItc2FtIiwiZW1haWwiOiJzYW1AZXhhbXBsZS5jb20iLCJuYW1lIjoiU2F"
        + "tIiwibm9uY2UiOiJub25jZS0xIiwiaWF0IjoxNzkwMDAwMDAwLCJleHAiOjE3OTAwMDM2MDB9.FtvQnwxmn_tjsOOOwsR2XLnohu"
        + "Y9wG6f8L6rehS1b_Bzpg6y_x7j3EznPL6tVDqBMYUmMtRKXD7xzNPSqdecnCi0m3PkTrXRhGOxV-18gkee54gVhGCxwv40Vwh6bY"
        + "tzScFFKkJZ-mQ_etsZHWHoEKwFCcBb6_mJ9i8Z_W8Fkg_joOJUgmTwYDfO0Ms3twR923ex-YrZuavv31c62fqN_7NCS2FcQgdjUY"
        + "wyKdovio2efdBYM7RnauwI1gnt18XaBSi2UWGGMZyx6_Rfu79GqUuyHjOYzg92V0DxaNrw5Fzyj4tiDrytn_zTsyfcv2ss8Kwsft"
        + "y87eQswXh3TxFhpw"

    static var jwks: Data {
        return Data(("{\"keys\":[{\"kty\":\"EC\",\"kid\":\"other\",\"crv\":\"P-256\"},{\"kty\":\"RSA\",\"use\":\"sig\",\"alg\":\"RS256\","
            + "\"kid\":\"test-1\",\"n\":\"" + modulus + "\",\"e\":\"AQAB\"}]}").utf8)
    }
}

/// RS256 checked with plain arithmetic, so the test also runs where Apple's Security framework is missing.
enum PlainRSA {
    static let check: ChatGPTIdToken.SignatureCheck = { key, signed, sig in
        let n = words(key.modulus)
        guard sig.count == key.modulus.count else { return false }
        let s = words(sig)
        var x = s
        for _ in 0..<16 { x = multiply(x, x, n) }
        x = multiply(x, s, n)
        let info: [UInt8] = [0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05,
                             0x00, 0x04, 0x20]
        let tail = info + [UInt8](SHA256Pure.hash(signed))
        let pad = [UInt8](repeating: 0xff, count: key.modulus.count - tail.count - 3)
        return x == words(Data([0x00, 0x01] + pad + [0x00] + tail))
    }

    /// Big-endian bytes as little-endian 32-bit words.
    private static func words(_ d: Data) -> [UInt32] {
        let b = [UInt8](d)
        return stride(from: b.count, to: 0, by: -4).map { end in
            b[max(0, end - 4)..<end].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
    }

    /// a * b mod n, one bit at a time.
    private static func multiply(_ a: [UInt32], _ b: [UInt32], _ n: [UInt32]) -> [UInt32] {
        var r = [UInt32](repeating: 0, count: n.count + 1)
        let m = n + [0]
        for w in stride(from: b.count - 1, through: 0, by: -1) {
            for bit in stride(from: 31, through: 0, by: -1) {
                add(&r, r)
                if !less(r, m) { subtract(&r, m) }
                if (b[w] >> UInt32(bit)) & 1 == 1 {
                    add(&r, a + [0])
                    if !less(r, m) { subtract(&r, m) }
                }
            }
        }
        return Array(r.dropLast())
    }

    private static func add(_ x: inout [UInt32], _ y: [UInt32]) {
        var carry: UInt64 = 0
        for i in 0..<x.count {
            let t = UInt64(x[i]) + UInt64(y[i]) + carry
            x[i] = UInt32(truncatingIfNeeded: t)
            carry = t >> 32
        }
    }

    private static func subtract(_ x: inout [UInt32], _ y: [UInt32]) {
        var borrow: Int64 = 0
        for i in 0..<x.count {
            var t = Int64(x[i]) - Int64(y[i]) - borrow
            borrow = t < 0 ? 1 : 0
            if t < 0 { t += 1 << 32 }
            x[i] = UInt32(t)
        }
    }

    private static func less(_ x: [UInt32], _ y: [UInt32]) -> Bool {
        for i in stride(from: x.count - 1, through: 0, by: -1) where x[i] != y[i] { return x[i] < y[i] }
        return false
    }
}

/// OpenAI, played on this machine: answers each address from a list and writes down what was asked. No request ever
/// leaves the test.
final class FakeOpenAI: ChatGPTNet, @unchecked Sendable {
    enum Answer {
        case reply(Int, String)
        case broken
        /// A stream: its lines, and whether the connection then breaks.
        case stream([String], broken: Bool)
    }

    struct Gone: Error {}

    private let lock = NSLock()
    private var answers: [String: [Answer]] = [:]
    private var log: [(path: String, form: [String: String], bearer: String?, json: [String: Any])] = []
    var delay: UInt64 = 0

    static let config = "{\"issuer\":\"https://auth.openai.com\",\"jwks_uri\":\"https://auth.openai.com/keys\","
        + "\"revocation_endpoint\":\"https://auth.openai.com/revoke\"}"
    static let modelList = "{\"models\":[{\"slug\":\"hidden-1\",\"display_name\":\"Hidden\",\"visibility\":\"hide\"},"
        + "{\"slug\":\"gpt-a\",\"display_name\":\"GPT A\",\"visibility\":\"list\"},"
        + "{\"slug\":\"gpt-b\",\"display_name\":\"GPT B\",\"visibility\":\"list\"}]}"

    init() {
        answers["/.well-known/openid-configuration"] = [.reply(200, FakeOpenAI.config)]
        answers["/keys"] = [.reply(200, String(decoding: MadeUpKey.jwks, as: UTF8.self))]
        answers["/revoke"] = [.reply(200, "")]
        answers["/v1/models"] = [.reply(200, FakeOpenAI.modelList)]
    }

    /// The answers for one address, in order; the last one repeats.
    func set(_ path: String, _ a: Answer...) {
        lock.withLock { answers[path] = a }
    }

    func asked(_ path: String) -> [(path: String, form: [String: String], bearer: String?, json: [String: Any])] {
        return lock.withLock { log.filter { $0.path == path } }
    }

    private func next(_ r: URLRequest) -> Answer {
        return lock.withLock {
            let path = r.url?.path ?? ""
            let text = String(decoding: r.httpBody ?? Data(), as: UTF8.self)
            let isForm = r.value(forHTTPHeaderField: "content-type") == "application/x-www-form-urlencoded"
            log.append((path, isForm ? ChatGPTCallback.query(text) ?? [:] : [:],
                        r.value(forHTTPHeaderField: "authorization"), isForm ? [:] : JSON.parse(text) ?? [:]))
            guard var list = answers[path], let a = list.first else { return .broken }
            if list.count > 1 {
                list.removeFirst()
                answers[path] = list
            }
            return a
        }
    }

    func send(_ request: URLRequest) async throws -> ChatGPTAnswer {
        let a = next(request)
        if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
        switch a {
        case .reply(let status, let text): return ChatGPTAnswer(status: status, data: Data(text.utf8))
        case .broken, .stream: throw Gone()
        }
    }

    func open(_ request: URLRequest) async throws -> ChatGPTOpened {
        let none = AsyncThrowingStream<String, Error> { $0.finish() }
        switch next(request) {
        case .broken: throw Gone()
        case .reply(let status, let text): return ChatGPTOpened(status: status, body: Data(text.utf8), lines: none)
        case .stream(let lines, let broken):
            return ChatGPTOpened(status: 200, body: Data(), lines: AsyncThrowingStream<String, Error> { c in
                for l in lines { c.yield(l) }
                if broken { c.finish(throwing: Gone()) } else { c.finish() }
            })
        }
    }
}

/// What the app would put in the Keychain.
final class KeptBox: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [ChatGPTRecord] = []
    func add(_ r: ChatGPTRecord) { lock.withLock { all.append(r) } }
    var last: ChatGPTRecord? { return lock.withLock { all.last } }
}
