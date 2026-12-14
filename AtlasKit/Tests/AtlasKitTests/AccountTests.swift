import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AtlasKit

final class AccountTests: XCTestCase {
    let account = LaptopAccount(base: URL(string: "https://atlas.example.test/")!, token: "tok-123")

    func testRequestHeaders() {
        let r = account.request("/api/session", origin: false)
        XCTAssertEqual(r.url?.absoluteString, "https://atlas.example.test/api/session")
        XCTAssertEqual(r.httpMethod, "GET")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Cookie"), "__Host-buddy=tok-123")
        XCTAssertNil(r.value(forHTTPHeaderField: "Origin"))
        XCTAssertEqual(r.value(forHTTPHeaderField: "User-Agent"), "AtlasiOS/1")
        let p = account.request("/api/logout", method: "POST")
        XCTAssertEqual(p.httpMethod, "POST")
        XCTAssertEqual(p.value(forHTTPHeaderField: "Origin"), "https://atlas.example.test")
    }

    func testSocketURL() {
        XCTAssertEqual(account.socketURL("/api/ws?visible=1&notices=1").absoluteString,
                       "wss://atlas.example.test/api/ws?visible=1&notices=1")
    }

    func testTokenIsNeverPrinted() {
        XCTAssertFalse(account.description.contains("tok-123"))
        XCTAssertFalse(account.debugDescription.contains("tok-123"))
        XCTAssertFalse("\(account)".contains("tok-123"))
        XCTAssertEqual(account.exportToken(), "tok-123")
    }

    func testSessionStateParsing() {
        XCTAssertEqual(SessionAPI.parse(["state": "approved", "device": "iPhone"]), SessionState.approved)
        XCTAssertEqual(SessionAPI.parse(["state": "pending", "code": "482913"]), SessionState.pending(code: "482913"))
        XCTAssertEqual(SessionAPI.parse(["state": "none", "password_set": true]), SessionState.none)
        XCTAssertEqual(SessionAPI.parse(["state": "weird"]), SessionState.unreachable)
    }

    func testJsonHelpers() {
        XCTAssertEqual(JSON.bool(1), true)
        XCTAssertEqual(JSON.bool(0), false)
        XCTAssertEqual(JSON.bool(true), true)
        XCTAssertEqual(JSON.int("12"), 12)
        XCTAssertEqual(JSON.int(12.0), 12)
        XCTAssertNil(JSON.int(12.5))
        XCTAssertEqual(JSON.idString(7), "7")
        XCTAssertEqual(JSON.idString("g:abc"), "g:abc")
        XCTAssertNil(JSON.double(Double.nan))
    }
}
