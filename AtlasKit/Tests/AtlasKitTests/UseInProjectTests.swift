import XCTest
@testable import AtlasKit

final class UseInProjectTests: XCTestCase {
    func testProjectNames() {
        let n = UseInProject.projectNames(json: ["projects": [["name": "atlas"], ["name": "site"], ["name": "atlas"], ["x": 1]], "passkey": true])
        XCTAssertEqual(n, ["atlas", "site"])
        XCTAssertEqual(UseInProject.projectNames(json: [:]), [])
    }

    func testDefaultPrompt() {
        XCTAssertEqual(UseInProject.defaultPrompt(title: "Cool tip", link: "https://example.com/a"), "Use this: Cool tip https://example.com/a")
        XCTAssertEqual(UseInProject.defaultPrompt(title: "", link: "https://example.com/a"), "Use this: https://example.com/a")
    }

    func testJobTextHasLinkTitleSummary() {
        let t = UseInProject.jobText(prompt: "Use this", title: "Cool tip", link: "https://example.com/a", summary: "It shows a trick.")
        XCTAssertTrue(t.hasPrefix("Use this"))
        XCTAssertTrue(t.contains("Title: Cool tip"))
        XCTAssertTrue(t.contains("Link: https://example.com/a"))
        XCTAssertTrue(t.contains("What it says: It shows a trick."))
    }

    func testJobTextIsCapped() {
        let t = UseInProject.jobText(prompt: "Go", title: "T", link: "https://example.com", summary: String(repeating: "a", count: 9000))
        XCTAssertLessThanOrEqual(t.count, UseInProject.maxText)
        XCTAssertTrue(t.contains("Link: https://example.com"))
    }

    func testFormBody() {
        let d = UseInProject.formBody(fields: [("project", "atlas"), ("text", "hi")], boundary: "B")
        let s = String(decoding: d, as: UTF8.self)
        XCTAssertTrue(s.contains("name=\"project\"\r\n\r\natlas\r\n"))
        XCTAssertTrue(s.hasSuffix("--B--\r\n"))
    }
}
