import XCTest
@testable import AtlasKit

final class ActivityPlanTests: XCTestCase {
    let now = 1_766_000_000.0

    func session(_ id: String, _ status: String, minutesAgo: Double) -> AgentSession {
        return AgentSession(json: ["id": id, "status": status, "last_event_at": now - minutesAgo * 60])!
    }

    func shown(_ s: [AgentSession], showing: String? = nil, notice: LinkNotice = .none) -> String? {
        if case .show(let a) = ActivityPlan.work(s, showing: showing, notice: notice, now: now) { return a.id }
        return nil
    }

    func testAQuietSessionDoesNotCount() {
        XCTAssertEqual(shown([session("a", "working", minutesAgo: 9)]), "a")
        XCTAssertNil(shown([session("a", "working", minutesAgo: 10)], showing: "a"))
        XCTAssertEqual(shown([session("a", "waiting", minutesAgo: 29)]), "a")
        XCTAssertNil(shown([session("a", "waiting", minutesAgo: 30)], showing: "a"))
        XCTAssertNil(shown([session("a", "idle", minutesAgo: 0), session("b", "ended", minutesAgo: 0)]))
        XCTAssertNil(shown([]))
        // No time at all: old.
        XCTAssertNil(shown([AgentSession(json: ["id": "a", "status": "working"])!]))
    }

    func testWhichOne() {
        let a = session("a", "working", minutesAgo: 5)
        let b = session("b", "working", minutesAgo: 1)
        XCTAssertEqual(shown([a, b]), "b")
        XCTAssertEqual(shown([a, b], showing: "a"), "a")
        XCTAssertEqual(shown([a, b, session("c", "waiting", minutesAgo: 8)], showing: "a"), "c")
        XCTAssertEqual(shown([b], showing: "a"), "b")
    }

    func testLaptopOffEndsItAndReconnectingStartsNothing() {
        let a = session("a", "working", minutesAgo: 1)
        XCTAssertNil(shown([a], showing: "a", notice: .off))
        XCTAssertEqual(shown([a], showing: "a", notice: .connecting), "a")
        XCTAssertNil(shown([a], notice: .connecting))
    }

    func testUpdates() {
        let t = Date(timeIntervalSince1970: now)
        XCTAssertTrue(ActivityPlan.needsUpdate(changed: true, lastUpdate: t, now: t))
        XCTAssertFalse(ActivityPlan.needsUpdate(changed: false, lastUpdate: t, now: t.addingTimeInterval(59)))
        XCTAssertTrue(ActivityPlan.needsUpdate(changed: false, lastUpdate: t, now: t.addingTimeInterval(60)))
        XCTAssertLessThan(ActivityPlan.refreshEvery + 30, ActivityPlan.staleAfter)
    }

    func testReminderEndsWithinAMinute() {
        let ring = Date(timeIntervalSince1970: now)
        XCTAssertFalse(ActivityPlan.reminderIsOver(ring: ring, now: ring.addingTimeInterval(5)))
        XCTAssertTrue(ActivityPlan.reminderIsOver(ring: ring, now: ring.addingTimeInterval(20)))
        // The app looks every 30 seconds.
        XCTAssertLessThanOrEqual(ActivityPlan.afterRing + 30, 60)
    }
}
