import XCTest
@testable import AtlasKit

final class DeviceKeyMathTests: XCTestCase {
    func hex(_ d: Data) -> String { return SHA256Pure.hex(d) }

    func testSha256Vectors() {
        XCTAssertEqual(hex(SHA256Pure.hash(Data("abc".utf8))),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(hex(SHA256Pure.hash(Data())),
                       "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        // 56 bytes: the padding spills into a second block
        XCTAssertEqual(hex(SHA256Pure.hash(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    func testCodeIsFirstFourBytesModAMillion() {
        // sha256(00 01 .. 0f) starts be45cb26 = 3192777510; mod 1,000,000 = 245030 (computed with Python)
        let cred = Data((0..<16).map { UInt8($0) })
        XCTAssertEqual(DeviceKeyMath.code(credentialId: cred), "245030")
        XCTAssertEqual(DeviceKeyMath.code(credentialId: Data(repeating: 0xff, count: 16)), "967956")
    }

    func testSpacedCode() {
        XCTAssertEqual(DeviceKeyMath.spaced("245030"), "245 030")
        XCTAssertEqual(DeviceKeyMath.spaced("12"), "12")
    }

    func testClientDataJSONIsExact() {
        let d = DeviceKeyMath.clientDataJSON(challenge: "abc-_", rpId: "atlas.example.test")
        XCTAssertEqual(String(data: d, encoding: .utf8),
                       "{\"type\":\"webauthn.get\",\"challenge\":\"abc-_\",\"origin\":\"https://atlas.example.test\"}")
    }

    func testAuthenticatorDataLayout() {
        let ad = DeviceKeyMath.authenticatorData(rpId: "atlas.example.test", counter: 7)
        XCTAssertEqual(ad.count, 37)
        XCTAssertEqual(hex(ad),
                       "12c3e6c8b9978731333ba468e1150c31923f0632647c3857284c6c37282d2f200500000007")
        let big = DeviceKeyMath.authenticatorData(rpId: "atlas.example.test", counter: 0x01020304)
        XCTAssertEqual(Array(big.suffix(5)), [0x05, 1, 2, 3, 4])
    }

    func testSignedBytes() {
        let ad = DeviceKeyMath.authenticatorData(rpId: "atlas.example.test", counter: 7)
        let cd = DeviceKeyMath.clientDataJSON(challenge: "abc-_", rpId: "atlas.example.test")
        let signed = DeviceKeyMath.signedBytes(authData: ad, clientData: cd)
        XCTAssertEqual(signed.count, 69)
        XCTAssertEqual(hex(signed),
                       "12c3e6c8b9978731333ba468e1150c31923f0632647c3857284c6c37282d2f200500000007"
                       + "d6c31798bac73675014fcbde5384d6123cd7c5b093ddc5a09c683a2de7e08960")
    }

    func testBase64urlHasNoPaddingAndRoundTrips() {
        let d = Data([0xfb, 0xff, 0xfe, 0x01])
        XCTAssertEqual(DeviceKeyMath.base64url(d), "-__-AQ")
        XCTAssertEqual(DeviceKeyMath.fromBase64url("-__-AQ"), d)
        XCTAssertEqual(DeviceKeyMath.base64url(Data()), "")
    }

    func testAssertionShape() {
        let cred = Data([1, 2, 3])
        let a = DeviceKeyMath.assertion(credentialId: cred, clientData: Data("x".utf8), authData: Data([9]), derSignature: Data([0x30, 0]))
        XCTAssertEqual(a["id"] as? String, "AQID")
        XCTAssertEqual(a["rawId"] as? String, "AQID")
        XCTAssertEqual(a["type"] as? String, "public-key")
        let resp = a["response"] as? [String: Any]
        XCTAssertEqual(resp?["clientDataJSON"] as? String, "eA")
        XCTAssertEqual(resp?["authenticatorData"] as? String, "CQ")
        XCTAssertEqual(resp?["signature"] as? String, "MAA")
        XCTAssertTrue(resp?["userHandle"] is NSNull)
        XCTAssertNotNil(JSON.encode(["credential": a]))
    }

    func testDerSignatureFromRaw() {
        var raw = [UInt8](repeating: 0, count: 64)
        raw[0] = 0x80
        for i in 1..<32 { raw[i] = 1 }
        raw[32] = 0
        raw[33] = 5
        for i in 34..<64 { raw[i] = 2 }
        let der = DeviceKeyMath.derSignature(fromRaw: Data(raw))
        XCTAssertEqual(der.map { hex($0) },
                       "30440221008001010101010101010101010101010101010101010101010101010101010101021f05020202020202020202020202020202020202020202020202020202020202")
        XCTAssertNil(DeviceKeyMath.derSignature(fromRaw: Data([1, 2, 3])))
    }
}
