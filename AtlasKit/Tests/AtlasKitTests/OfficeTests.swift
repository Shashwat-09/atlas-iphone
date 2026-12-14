import XCTest
@testable import AtlasKit

final class OfficeTests: XCTestCase {
    func session(_ id: String, status: String = "working", at: Double = 1000, tool: String = "", action: String = "", project: String = "atlas") -> AgentSession {
        AgentSession(json: ["id": id, "agent": "claude", "project": project, "status": status,
                            "last_action": action, "last_event_at": at, "last_tool": tool])!
    }

    func ask(_ id: String, session: String) -> Permission {
        Permission(json: ["id": id, "agent": "claude", "session_id": session, "summary": "Run tests?"])!
    }

    // MARK: sprites

    func testHashIsStableAndLooksAreInRange() {
        XCTAssertEqual(OfficeArt.hash("abc"), OfficeArt.hash("abc"))
        XCTAssertNotEqual(OfficeArt.hash("abc"), OfficeArt.hash("abd"))
        for id in ["a", "b", "session-9", "☃"] {
            let l = OfficeArt.lookFor(id)
            XCTAssertTrue((0..<5).contains(l.skin))
            XCTAssertTrue((0..<6).contains(l.hair))
            XCTAssertTrue((0..<OfficeArt.hairStyles).contains(l.style))
            XCTAssertEqual(l, OfficeArt.lookFor(id))
        }
    }

    func testAccentFallsBack() {
        XCTAssertEqual(OfficeArt.accent("claude")[0], OfficeArt.hex("#d9744f"))
        XCTAssertEqual(OfficeArt.accent("unknown").count, 3)
    }

    func testEveryPersonDrawsInsideItsBox() {
        for id in (0..<30).map({ "s\($0)" }) {
            let look = OfficeArt.lookFor(id)
            for frame in 0..<2 {
                let px = OfficeArt.person(look: look, agent: "claude", frame: frame)
                XCTAssertGreaterThan(px.count, 60)
                for p in px {
                    XCTAssertTrue(p.x >= 0 && p.x < OfficeArt.personW, "x \(p.x)")
                    XCTAssertTrue(p.y >= 0 && p.y < 16, "y \(p.y)")
                }
            }
        }
    }

    func testTypingFramesDiffer() {
        let look = OfficeArt.lookFor("x")
        XCTAssertNotEqual(OfficeArt.person(look: look, agent: "codex", frame: 0), OfficeArt.person(look: look, agent: "codex", frame: 1))
        XCTAssertNotEqual(OfficeArt.person(look: look, agent: "codex", frame: 0), OfficeArt.person(look: look, agent: "codex", frame: 0, asleep: true))
    }

    func testScreensStayInsideTheGlass() {
        let all: [OfficeScreen] = [.code, .read, .term, .web, .team, .list, .plug, .think, .wait, .done, .idle, .off]
        for s in all {
            for f in [0, 1, 7, 100] {
                let rects = OfficeArt.screen(s, agent: "claude", f: f, seed: 3)
                XCTAssertFalse(rects.isEmpty, s.rawValue)
                for r in rects {
                    XCTAssertTrue(r.x >= 0 && r.y >= 0 && r.x + r.w <= OfficeArt.glassW, "\(s) x")
                    XCTAssertTrue(r.y + r.h <= OfficeArt.glassH + 1, "\(s) y \(r)")
                }
            }
        }
    }

    // MARK: desks and activity

    func testDeskStates() {
        let now = 10_000.0
        XCTAssertEqual(OfficeLogic.deskFor(session("a", at: now - 10), permissions: [], now: now).state, .working)
        XCTAssertEqual(OfficeLogic.deskFor(session("a", at: now - 600), permissions: [], now: now).state, .quiet)
        XCTAssertEqual(OfficeLogic.deskFor(session("a", status: "waiting", at: now - 100), permissions: [], now: now).state, .waiting)
        XCTAssertEqual(OfficeLogic.deskFor(session("a", status: "waiting", at: now - 5000), permissions: [], now: now).state, .quiet)
        XCTAssertEqual(OfficeLogic.deskFor(session("a", status: "waiting", at: now - 5000), permissions: [ask("p", session: "a")], now: now).state, .waiting)
        XCTAssertEqual(OfficeLogic.deskFor(session("a", status: "done", at: now - 5000), permissions: [], now: now).state, .done)
        XCTAssertEqual(OfficeLogic.deskFor(session("a", status: "idle", at: now - 5), permissions: [], now: now).state, .idle)
    }

    func testScreenFollowsTheTool() {
        let now = 10_000.0
        func screen(_ tool: String) -> OfficeScreen {
            OfficeLogic.onScreen(OfficeLogic.deskFor(session("a", at: now, tool: tool), permissions: [], now: now))
        }
        XCTAssertEqual(screen("Bash"), .term)
        XCTAssertEqual(screen("Edit"), .code)
        XCTAssertEqual(screen("Grep"), .read)
        XCTAssertEqual(screen("WebFetch"), .web)
        XCTAssertEqual(screen("Task"), .team)
        XCTAssertEqual(screen("TodoWrite"), .list)
        XCTAssertEqual(screen("mcp__x__y"), .plug)
        XCTAssertEqual(screen(""), .think)
        let waiting = OfficeLogic.deskFor(session("a", status: "waiting", at: now), permissions: [], now: now)
        XCTAssertEqual(OfficeLogic.onScreen(waiting), .wait)
    }

    func testNowLineAndName() {
        let now = 10_000.0
        let d = OfficeLogic.deskFor(session("a", at: now, action: "Editing x"), permissions: [ask("p", session: "a")], now: now)
        XCTAssertEqual(OfficeLogic.nowLine(d), "Run tests?")
        let e = OfficeLogic.deskFor(session("b", at: now, action: "Editing x", project: ""), permissions: [], now: now)
        XCTAssertEqual(OfficeLogic.nowLine(e), "Editing x")
        XCTAssertEqual(OfficeLogic.deskName(e), AgentsLogic.agentName("claude"))
        XCTAssertEqual(OfficeLogic.deskName(d), "atlas")
    }

    func testSeatsStayPutAndOldOnesRest() {
        let now = 100_000.0
        let seating = OfficeSeating()
        var f = seating.arrange(agents: [session("a", at: now), session("b", at: now)], permissions: [], now: now)
        XCTAssertEqual(f.desks.map { $0.id }, ["a", "b"])
        // The stream moves the newest first; seats don't move.
        f = seating.arrange(agents: [session("b", at: now), session("a", at: now)], permissions: [], now: now)
        XCTAssertEqual(f.desks.map { $0.id }, ["a", "b"])
        // Idle for over ten minutes: rests, no desk.
        f = seating.arrange(agents: [session("a", at: now), session("b", status: "idle", at: now - 1200)], permissions: [], now: now)
        XCTAssertEqual(f.desks.map { $0.id }, ["a"])
        XCTAssertEqual(f.resting.map { $0.id }, ["b"])
        // A day old is gone.
        f = seating.arrange(agents: [session("c", at: now - 90_000)], permissions: [], now: now)
        XCTAssertTrue(f.desks.isEmpty && f.resting.isEmpty)
    }

    func testSummaryAndCounts() {
        let now = 10_000.0
        let seating = OfficeSeating()
        XCTAssertEqual(OfficeLogic.summary(seating.arrange(agents: [], permissions: [], now: now)), "Nobody at work")
        let f = seating.arrange(agents: [session("a", at: now), session("b", at: now), session("c", status: "waiting", at: now)],
                                permissions: [], now: now)
        XCTAssertEqual(OfficeLogic.summary(f), "1 needs you, 2 working")
        XCTAssertEqual(OfficeLogic.counts(f), OfficeCounts(working: 2, asking: 1, done: 0, quiet: 0))
    }

    // MARK: world

    func testLayoutAndHit() {
        let empty = OfficeLayout(desks: 0)
        XCTAssertEqual(empty.slots, 4)
        XCTAssertEqual(empty.rows, 2)
        XCTAssertEqual(OfficeLayout(desks: 5).slots, 6)
        let l = OfficeLayout(desks: 3)
        XCTAssertEqual(l.height, OfficeLayout.wallH + 2 * OfficeLayout.cellH + OfficeLayout.bottom)
        let o1 = l.origin(of: 1)
        XCTAssertEqual(o1.x, OfficeLayout.cellW)
        XCTAssertEqual(o1.y, OfficeLayout.wallH)
        XCTAssertEqual(l.slot(atX: 10, y: Double(OfficeLayout.wallH + 5), desks: 3), 0)
        XCTAssertEqual(l.slot(atX: 70, y: Double(OfficeLayout.wallH + 5), desks: 3), 1)
        XCTAssertEqual(l.slot(atX: 10, y: Double(OfficeLayout.wallH + OfficeLayout.cellH + 5), desks: 3), 2)
        XCTAssertNil(l.slot(atX: 70, y: Double(OfficeLayout.wallH + OfficeLayout.cellH + 5), desks: 3))
        XCTAssertNil(l.slot(atX: 10, y: 5, desks: 3))
        XCTAssertNil(l.slot(atX: 200, y: 40, desks: 3))
    }

    func testScaleAndDaypartAndMotion() {
        XCTAssertEqual(OfficeLayout.scale(forWidth: 390), 3)
        XCTAssertEqual(OfficeLayout.scale(forWidth: 100), 1)
        XCTAssertEqual(OfficeDaypart.of(hour: 3), .night)
        XCTAssertEqual(OfficeDaypart.of(hour: 6), .dawn)
        XCTAssertEqual(OfficeDaypart.of(hour: 12), .day)
        XCTAssertEqual(OfficeDaypart.of(hour: 18), .dusk)
        XCTAssertEqual(OfficeMotion.hands(time: 0, state: .idle), 0)
        XCTAssertEqual(OfficeMotion.screenFrame(time: 5, moving: false), 0)
        XCTAssertGreaterThan(OfficeMotion.screenFrame(time: 0, moving: true), 0)
        XCTAssertNotNil(OfficeMotion.bubble(for: .waiting, time: 0))
        XCTAssertNil(OfficeMotion.bubble(for: .working, time: 0))
    }
}
