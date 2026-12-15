import XCTest
@testable import AtlasKit

final class LearnedTests: XCTestCase {
    let reply: [String: Any] = ["items": [
        ["text": "Planned the trip to example.com", "kind": "summary", "label": "Chat", "at": 1_765_800_000.0, "today": true],
        ["text": "Likes oat milk", "kind": "fact", "label": "Food", "at": 1_765_700_000.0, "today": true],
        ["text": "Sister is called Mia", "kind": "fact", "label": "", "at": 1_765_300_000.0, "today": false],
        ["kind": "fact"]
    ]]

    func testDecodeSkipsBadRows() {
        let items = LearnedItem.list(reply)
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].kind, "summary")
        XCTAssertEqual(items[0].at, 1_765_800_000.0)
        XCTAssertTrue(items[1].today)
        XCTAssertFalse(items[2].today)
    }

    func testCaptions() {
        let items = LearnedItem.list(reply)
        XCTAssertEqual(items[0].caption, "Chat")
        XCTAssertEqual(items[1].caption, "Food")
        XCTAssertEqual(items[2].caption, "Fact")
    }

    func testGroupsKeepOrder() {
        let g = LearnedGroups(LearnedItem.list(reply))
        XCTAssertEqual(g.today.map { $0.text }, ["Planned the trip to example.com", "Likes oat milk"])
        XCTAssertEqual(g.earlier.map { $0.text }, ["Sister is called Mia"])
        XCTAssertFalse(g.isEmpty)
        XCTAssertTrue(LearnedGroups(LearnedItem.list([:])).isEmpty)
    }
}
