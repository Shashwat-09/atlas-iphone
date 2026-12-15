import XCTest
@testable import AtlasKit

final class OfflineCacheTests: XCTestCase {
    func testRoundTrip() throws {
        var c = OfflineCache()
        let t = Date(timeIntervalSince1970: 1_765_000_000)
        c.set("save", ["items": [["id": 1, "title": "Pasta", "cover": 1]], "total": 1], at: t)
        c.set("brain", ["groups": [["id": "people", "name": "People", "count": 2]]], at: t.addingTimeInterval(60))
        let data = try XCTUnwrap(c.encoded())
        let back = try XCTUnwrap(OfflineCache.decode(data))
        XCTAssertEqual(back.sections.count, 2)
        let items = JSON.dicts(back.data("save")?["items"])
        XCTAssertEqual(items.compactMap { SaveBrief(json: $0) }.first?.title, "Pasta")
        XCTAssertEqual(JSON.dicts(back.data("brain")?["groups"]).compactMap { BrainGroup(json: $0) }.first?.name, "People")
        XCTAssertEqual(back.savedAt, t.addingTimeInterval(60))
        XCTAssertEqual(back.savedAt("save"), t)
    }

    func testBadFileGivesNil() {
        XCTAssertNil(OfflineCache.decode(Data("nope".utf8)))
        XCTAssertNil(OfflineCache.decode(Data("{\"v\":99,\"sections\":{}}".utf8)))
        XCTAssertNil(OfflineCache.decode(Data("[]".utf8)))
    }

    func testEmptyHasNoTime() {
        let c = OfflineCache()
        XCTAssertTrue(c.isEmpty)
        XCTAssertNil(c.savedAt)
        XCTAssertTrue(OfflineCache.savedLine(savedAt: nil).hasPrefix("Laptop is off"))
    }

    func testHomeSnapshotDropsPrivateParts() {
        let hello: [String: Any] = ["version": "1", "todos": [["id": 1, "text": "a"]],
                                    "clipboard": [["id": "9", "text": "secret"]], "confirms": [["id": "c"]], "media": ["title": "x"]]
        let kept = OfflineCache.homeSnapshot(hello)
        XCTAssertNotNil(kept["todos"])
        XCTAssertNil(kept["clipboard"])
        XCTAssertNil(kept["confirms"])
        XCTAssertNil(kept["media"])
        let s = AtlasState.fromSnapshot(kept)
        XCTAssertEqual(s.todos.first?.text, "a")
        XCTAssertTrue(s.clipboard.isEmpty)
    }

    func testNotesStateUpdatesSavedHome() {
        let saved: [String: Any] = ["todos": [["id": 1, "text": "old"]], "notes": []]
        let e = AtlasEvent(type: "notes.state", payload: ["todos": [["id": 2, "text": "new"]]], ts: 1)
        let out = OfflineCache.home(saved, after: e)
        XCTAssertEqual(AtlasState.fromSnapshot(out).todos.first?.text, "new")
        let other = AtlasEvent(type: "media.state", payload: ["todos": []], ts: 1)
        XCTAssertEqual(AtlasState.fromSnapshot(OfflineCache.home(saved, after: other)).todos.first?.text, "old")
    }

    func testSavedLine() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let loc = Locale(identifier: "en_US")
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let same = OfflineCache.savedLine(savedAt: now.addingTimeInterval(-600), now: now, calendar: cal, locale: loc)
        XCTAssertTrue(same.hasPrefix("Laptop is off \u{2014} showing what was saved at "), same)
        XCTAssertFalse(same.contains("Dec"), same)
        let old = OfflineCache.savedLine(savedAt: now.addingTimeInterval(-3 * 86400), now: now, calendar: cal, locale: loc)
        XCTAssertTrue(old.contains("Dec"), old)
    }
}
