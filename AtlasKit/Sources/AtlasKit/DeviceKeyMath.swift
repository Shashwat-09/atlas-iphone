import Foundation

/// A small pure-Swift SHA-256 (no CryptoKit, so it also runs on Linux).
public enum SHA256Pure {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 {
        return (x >> n) | (x << (32 - n))
    }

    public static func hash(_ input: Data) -> Data {
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        var msg = [UInt8](input)
        let bitLength = UInt64(msg.count) * 8
        msg.append(0x80)
        while msg.count % 64 != 56 { msg.append(0) }
        var shift = 56
        while shift >= 0 {
            msg.append(UInt8((bitLength >> UInt64(shift)) & 0xff))
            shift -= 8
        }
        var w = [UInt32](repeating: 0, count: 64)
        var offset = 0
        while offset < msg.count {
            for i in 0..<16 {
                let j = offset + i * 4
                w[i] = (UInt32(msg[j]) << 24) | (UInt32(msg[j + 1]) << 16) | (UInt32(msg[j + 2]) << 8) | UInt32(msg[j + 3])
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
            for i in 0..<64 {
                let bigS1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ (~e & g)
                let t1 = hh &+ bigS1 &+ ch &+ k[i] &+ w[i]
                let bigS0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let t2 = bigS0 &+ maj
                hh = g
                g = f
                f = e
                e = d &+ t1
                d = c
                c = b
                b = a
                a = t1 &+ t2
            }
            h[0] = h[0] &+ a
            h[1] = h[1] &+ b
            h[2] = h[2] &+ c
            h[3] = h[3] &+ d
            h[4] = h[4] &+ e
            h[5] = h[5] &+ f
            h[6] = h[6] &+ g
            h[7] = h[7] &+ hh
            offset += 64
        }
        var out = [UInt8]()
        out.reserveCapacity(32)
        for word in h {
            out.append(UInt8((word >> 24) & 0xff))
            out.append(UInt8((word >> 16) & 0xff))
            out.append(UInt8((word >> 8) & 0xff))
            out.append(UInt8(word & 0xff))
        }
        return Data(out)
    }

    public static func hex(_ data: Data) -> String {
        return data.map { String(format: "%02x", $0) }.joined()
    }
}

/// The exact bytes for unlocking the laptop with the phone's device key (CONTRACT section 10). Pure: no keys in here.
public enum DeviceKeyMath {
    /// The 6-digit code shown on both screens: first 4 bytes of SHA-256(credential id), big-endian, mod 1,000,000.
    public static func code(credentialId: Data) -> String {
        let d = [UInt8](SHA256Pure.hash(credentialId))
        let v = (UInt32(d[0]) << 24) | (UInt32(d[1]) << 16) | (UInt32(d[2]) << 8) | UInt32(d[3])
        let n = Int(v) % 1_000_000
        let s = String(n)
        return String(repeating: "0", count: max(0, 6 - s.count)) + s
    }

    /// "245030" -> "245 030".
    public static func spaced(_ code: String) -> String {
        guard code.count == 6 else { return code }
        let mid = code.index(code.startIndex, offsetBy: 3)
        return String(code[code.startIndex..<mid]) + " " + String(code[mid...])
    }

    /// {"type":"webauthn.get","challenge":"...","origin":"https://<rpId>"}: built by hand so the bytes are exact.
    public static func clientDataJSON(challenge: String, rpId: String) -> Data {
        let s = "{\"type\":\"webauthn.get\",\"challenge\":\"" + challenge + "\",\"origin\":\"https://" + rpId + "\"}"
        return Data(s.utf8)
    }

    /// SHA-256(rpId) || 0x05 (user present + verified) || counter, 4 bytes big-endian.
    public static func authenticatorData(rpId: String, counter: UInt32) -> Data {
        var out = [UInt8](SHA256Pure.hash(Data(rpId.utf8)))
        out.append(0x05)
        out.append(UInt8((counter >> 24) & 0xff))
        out.append(UInt8((counter >> 16) & 0xff))
        out.append(UInt8((counter >> 8) & 0xff))
        out.append(UInt8(counter & 0xff))
        return Data(out)
    }

    /// What the device key signs: authenticatorData || SHA-256(clientDataJSON).
    public static func signedBytes(authData: Data, clientData: Data) -> Data {
        var out = authData
        out.append(SHA256Pure.hash(clientData))
        return out
    }

    /// The `credential` for unlock.finish. All fields base64url without padding.
    public static func assertion(credentialId: Data, clientData: Data, authData: Data, derSignature: Data) -> [String: Any] {
        let id = base64url(credentialId)
        let response: [String: Any] = [
            "clientDataJSON": base64url(clientData),
            "authenticatorData": base64url(authData),
            "signature": base64url(derSignature),
            "userHandle": NSNull(),
        ]
        return ["id": id, "rawId": id, "type": "public-key", "response": response]
    }

    /// A raw 64-byte ECDSA signature (r || s, as CryptoKit gives it) as DER.
    public static func derSignature(fromRaw raw: Data) -> Data? {
        let b = [UInt8](raw)
        guard b.count == 64 else { return nil }
        func integer(_ part: [UInt8]) -> [UInt8] {
            var x = part
            while x.count > 1 && x[0] == 0 { x.removeFirst() }
            if x[0] & 0x80 != 0 { x.insert(0, at: 0) }
            return [0x02, UInt8(x.count)] + x
        }
        let body = integer(Array(b[0..<32])) + integer(Array(b[32..<64]))
        return Data([0x30, UInt8(body.count)] + body)
    }

    public static func base64url(_ data: Data) -> String {
        var s = data.base64EncodedString()
        s = s.replacingOccurrences(of: "+", with: "-")
        s = s.replacingOccurrences(of: "/", with: "_")
        while s.hasSuffix("=") { s.removeLast() }
        return s
    }

    public static func fromBase64url(_ text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }
}
