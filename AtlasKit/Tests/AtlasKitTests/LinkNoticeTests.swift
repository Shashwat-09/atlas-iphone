import XCTest
@testable import AtlasKit

final class LinkNoticeTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_766_000_000)

    func testOpeningSaysConnectingNeverOff() {
        let w = LinkWatch(now: t0)
        XCTAssertEqual(w.notice(now: t0), .connecting)
        // No try has failed yet, however long it takes.
        XCTAssertEqual(w.notice(now: t0.addingTimeInterval(20)), .connecting)
        XCTAssertNil(w.recheck(now: t0))
    }

    func testOffOnlyAfterAFailedTryAndTheFirstSeconds() {
        var w = LinkWatch(now: t0)
        w.changed(to: .connecting, now: t0)
        w.changed(to: .offline, now: t0.addingTimeInterval(1))
        XCTAssertEqual(w.notice(now: t0.addingTimeInterval(1)), .connecting)
        XCTAssertEqual(w.recheck(now: t0.addingTimeInterval(1)) ?? 0, 7, accuracy: 0.001)
        XCTAssertEqual(w.notice(now: t0.addingTimeInterval(8)), .off)
        XCTAssertNil(w.recheck(now: t0.addingTimeInterval(8)))
        // The next try does not make the line flicker.
        w.changed(to: .connecting, now: t0.addingTimeInterval(9))
        XCTAssertEqual(w.notice(now: t0.addingTimeInterval(9)), .off)
    }

    func testOnlineHidesTheLineAtOnceAndALostLinkStartsAgain() {
        var w = LinkWatch(now: t0)
        w.changed(to: .connecting, now: t0)
        w.changed(to: .offline, now: t0.addingTimeInterval(1))
        w.changed(to: .connecting, now: t0.addingTimeInterval(30))
        w.changed(to: .online, now: t0.addingTimeInterval(31))
        XCTAssertEqual(w.notice(now: t0.addingTimeInterval(31)), .none)
        let lost = t0.addingTimeInterval(5000)
        w.changed(to: .offline, now: lost)
        XCTAssertEqual(w.notice(now: lost), .connecting)
        XCTAssertEqual(w.notice(now: lost.addingTimeInterval(9)), .connecting)
        w.changed(to: .connecting, now: lost.addingTimeInterval(9))
        w.changed(to: .offline, now: lost.addingTimeInterval(10))
        XCTAssertEqual(w.notice(now: lost.addingTimeInterval(10)), .off)
    }

    func testComingBackToTheFrontStartsAgain() {
        var w = LinkWatch(now: t0)
        w.changed(to: .connecting, now: t0)
        w.changed(to: .offline, now: t0)
        XCTAssertEqual(w.notice(now: t0.addingTimeInterval(100)), .off)
        w.opened(now: t0.addingTimeInterval(100))
        XCTAssertEqual(w.notice(now: t0.addingTimeInterval(100)), .connecting)
    }

    func testLastSeenCountsEveryAnswerButWritesRarely() {
        var s = LastSeen(saved: t0)
        XCTAssertEqual(s.at, t0)
        XCTAssertFalse(s.heard(now: t0.addingTimeInterval(10)))
        XCTAssertEqual(s.at, t0.addingTimeInterval(10))
        XCTAssertTrue(s.heard(now: t0.addingTimeInterval(30)))
        XCTAssertFalse(s.heard(now: t0.addingTimeInterval(59)))
        XCTAssertTrue(s.heard(now: t0.addingTimeInterval(60)))
        // The clock was set back.
        XCTAssertTrue(s.heard(now: t0))
        var fresh = LastSeen()
        XCTAssertNil(fresh.at)
        XCTAssertTrue(fresh.heard(now: t0))
    }

    func testWords() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let loc = Locale(identifier: "en_US")
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        func line(_ n: LinkNotice, _ seen: Date?) -> String? {
            return LinkWords.line(n, lastSeen: seen, now: now, calendar: cal, locale: loc)
        }
        XCTAssertNil(line(.none, now))
        XCTAssertEqual(line(.connecting, now), "Connecting to your laptop\u{2026}")
        let same = line(.off, now.addingTimeInterval(-600)) ?? ""
        XCTAssertTrue(same.hasPrefix("Laptop is off. Last seen "), same)
        XCTAssertFalse(same.contains("Dec"), same)
        XCTAssertTrue((line(.off, now.addingTimeInterval(-3 * 86400)) ?? "").contains("Dec"))
        XCTAssertEqual(line(.off, nil), "Laptop is off. Nothing is saved on this phone yet.")
    }
}
