import XCTest
@testable import AtlasKit

/// A laptop that does each client_id once, as the real one does.
private struct FakeLaptop {
    var done: [String] = []
    var answersLost = 0

    mutating func take(_ r: ProjectRequest) -> ProjectSendResult {
        let cid = r.fields.first { $0.0 == "client_id" }?.1 ?? ""
        if !done.contains(cid) { done.append(cid) }
        if answersLost > 0 {
            answersLost -= 1
            return .later
        }
        return .from(status: 200, body: Data("{\"job\":{}}".utf8))
    }
}

final class ProjectQueueTests: XCTestCase {
    func request(_ id: String, hint: String = "") -> ProjectRequest {
        return ProjectRequest(id: id, saveId: 3, title: "Tip", project: "site", hint: hint, text: "Use this", at: 5)
    }

    func testSentOnceEvenWhenTheAnswerIsLostAndTheAppRestarts() throws {
        var laptop = FakeLaptop(answersLost: 1)
        var q = ProjectQueue()
        q.add(request("a"))
        q.add(request("a"))
        XCTAssertEqual(q.items.count, 1)
        q.settle("a", laptop.take(q.waiting[0]))
        XCTAssertEqual(q.waiting.count, 1)
        // The app is closed and opened: the same request, with the same id, goes again.
        q = ProjectQueue.decode(try XCTUnwrap(q.encoded()))
        q.settle("a", laptop.take(q.waiting[0]))
        XCTAssertTrue(q.items.isEmpty)
        XCTAssertEqual(laptop.done, ["a"])
    }

    func testRefusedStaysVisibleAndIsNotTriedAgain() throws {
        var q = ProjectQueue()
        q.add(request("a"))
        q.add(request("b"))
        q.settle("a", .from(status: 400, body: Data("{\"error\":\"That project is gone.\"}".utf8)))
        XCTAssertEqual(q.waiting.map { $0.id }, ["b"])
        XCTAssertEqual(q.item("a")?.error, "That project is gone.")
        XCTAssertEqual(ProjectQueue.decode(try XCTUnwrap(q.encoded())), q)
        q.remove("a")
        XCTAssertNil(q.item("a"))
    }

    func testResults() {
        XCTAssertEqual(ProjectSendResult.from(status: 204, body: Data()), .sent(""))
        let runs = "{\"job\":{\"id\":\"j\",\"stage_words\":\"Working\"},\"session_id\":\"s\",\"handoff\":false}"
        XCTAssertEqual(ProjectSendResult.from(status: 200, body: Data(runs.utf8)), .sent(""))
        let waits = "{\"job\":{\"id\":\"j\",\"stage_words\":\"Ready there.\"},\"session_id\":\"\",\"handoff\":true}"
        XCTAssertEqual(ProjectSendResult.from(status: 200, body: Data(waits.utf8)), .sent("Ready there."))
        XCTAssertEqual(ProjectWords.sent(to: "site", laptopSaid: ""), "Sent to site. You'll see it in Agents.")
        XCTAssertEqual(ProjectWords.sent(to: "site", laptopSaid: "Ready there."), "Ready there.")
        XCTAssertEqual(ProjectSendResult.from(status: 502, body: Data()), .later)
        XCTAssertEqual(ProjectSendResult.from(status: 0, body: Data()), .later)
        XCTAssertEqual(ProjectSendResult.from(status: 404, body: Data()), .refused("The laptop answered with error 404."))
    }

    func testCancel() {
        var q = ProjectQueue()
        q.add(request("a"))
        q.remove("a")
        XCTAssertTrue(q.items.isEmpty)
        q.settle("a", .later)
        XCTAssertTrue(q.items.isEmpty)
    }

    func testFields() {
        let f = Dictionary(uniqueKeysWithValues: request("a", hint: "work").fields)
        XCTAssertEqual(f, ["project": "site", "text": "Use this", "kind": "use", "client_id": "a", "hint": "work"])
        XCTAssertNil(request("a").fields.first { $0.0 == "hint" })
        let made = ProjectRequest(title: "", project: "", text: "").id
        XCTAssertNotNil(made.range(of: "^[A-Za-z0-9-]{1,64}$", options: .regularExpression))
        XCTAssertNotEqual(ProjectRequest(title: "", project: "", text: "").id, ProjectRequest(title: "", project: "", text: "").id)
    }
}
