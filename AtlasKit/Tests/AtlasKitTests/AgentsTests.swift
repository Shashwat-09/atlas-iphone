import XCTest
@testable import AtlasKit

final class AgentsTests: XCTestCase {
    func step(_ id: Int, _ kind: String, _ title: String, detail: String? = nil, at: Double = 1000) -> AgentStep {
        var j: [String: Any] = ["id": id, "session_id": "s", "agent": "claude", "kind": kind, "title": title, "at": at]
        if let d = detail { j["detail"] = d }
        return AgentStep(json: j)!
    }

    func testHistoryParses() {
        let p = HistoryPage(json: ["session": ["id": "s", "agent": "claude", "project": "atlas", "status": "working"],
                                   "steps": [["id": 1, "kind": "prompt", "title": "Fix it", "at": 5], ["kind": "bad"]],
                                   "more": true])
        XCTAssertEqual(p.steps.count, 1)
        XCTAssertEqual(p.session.project, "atlas")
        XCTAssertTrue(p.more)
    }

    func testReadsGroup() {
        let r = AgentsLogic.rows([step(1, "read", "Read a.ts"), step(2, "read", "Read b.ts"), step(3, "read", "Read c.ts")])
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].title, "Read 3 files")
        XCTAssertEqual(r[0].sub, "a.ts and 2 more")
    }

    func testEditAndCommandWording() {
        let r = AgentsLogic.rows([
            step(1, "edit", "Edit cache.ts", detail: "cache.ts\n+ a\n+ b\n- c"),
            step(2, "command", "Run: npm test"),
            step(3, "failed", "Failed: Run: npm test"),
            step(4, "prompt", "Fix the bug"),
        ])
        XCTAssertEqual(r[0].title, "Edited cache.ts")
        XCTAssertEqual(r[0].sub, "+2 -1")
        XCTAssertEqual(r[1].title, "Ran npm test")
        XCTAssertEqual(r[2].title, "Failed: npm test")
        XCTAssertEqual(r[3].title, "You asked")
        XCTAssertEqual(r[3].sub, "Fix the bug")
    }

    func testSessionsAndGroups() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let rows = [
            ["session_id": "a", "last_at": now.timeIntervalSince1970 - 60, "last_kind": "done", "last_title": "All set", "steps": 9],
            ["session_id": "b", "last_at": now.timeIntervalSince1970 - 40 * 86400, "first_prompt": "Hi"],
        ].compactMap { PastSession(json: $0) }
        XCTAssertEqual(AgentsLogic.rowLine(rows[0]), "Done: All set, 9 steps")
        XCTAssertEqual(AgentsLogic.rowLine(rows[1]), "Hi")
        let g = AgentsLogic.grouped(rows, now: now, calendar: cal)
        XCTAssertEqual(g.map { $0.name }, ["Today", "Earlier"])
        XCTAssertEqual(AgentsLogic.shortWhen(now.timeIntervalSince1970 - 5 * 60, now: now), "5m")
    }

    func testFilterMergeAndNames() {
        XCTAssertTrue(AgentsLogic.matches(.files, .edit))
        XCTAssertFalse(AgentsLogic.matches(.commands, .edit))
        let m = AgentsLogic.merged([step(1, "prompt", "a", at: 1)], [step(1, "prompt", "a", at: 1), step(2, "done", "b", at: 2)])
        XCTAssertEqual(m.map { $0.id }, [1, 2])
        XCTAssertEqual(AgentsLogic.agentName("claude"), "Claude Code")
        XCTAssertEqual(AgentsLogic.statusLabel("waiting"), "Needs you")
    }
}
