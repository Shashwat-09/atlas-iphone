import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AtlasKit

final class BrainMapTests: XCTestCase {
    private func sample() -> [String: Any] {
        return [
            "nodes": [
                ["id": "me", "kind": "you", "label": "Me", "weight": 5],
                ["id": "a", "kind": "person", "label": "Asha", "detail": "Sister", "weight": 3, "learned_at": 1_700_000_000],
                ["id": "b", "kind": "place", "label": "Pune", "details": ["Home town", "Lives here"], "weight": 1],
                ["id": "a", "kind": "person", "label": "Duplicate"],
                ["id": "c", "kind": "mystery", "label": "Odd"],
            ],
            "edges": [
                ["a": "me", "b": "a", "why": "family"],
                ["a": "a", "b": "a"],
                ["a": "a", "b": "zzz"],
                ["a": "b", "b": "me"],
            ],
            "kinds": ["person": "People you know"],
        ]
    }

    func testGraphCleansTheAnswer() {
        let g = BrainMap.graph(from: sample())
        XCTAssertEqual(g.nodes.map { $0.id }, ["me", "a", "b", "c"])
        XCTAssertEqual(g.nodes[3].kind, "chat")
        XCTAssertEqual(g.nodes[3].weight, 1)
        XCTAssertEqual(g.edges.count, 2)
        XCTAssertEqual(BrainMap.graph(from: nil), .empty)
        XCTAssertEqual(BrainMap.graph(from: [:]), .empty)
    }

    func testEmpty() {
        let g = BrainMap.graph(from: sample())
        XCTAssertFalse(BrainMap.isEmpty(sample(), graph: g))
        XCTAssertTrue(BrainMap.isEmpty(["empty": true, "nodes": []], graph: .empty))
        let one = ["nodes": [["id": "me", "kind": "you"]]] as [String: Any]
        XCTAssertTrue(BrainMap.isEmpty(one, graph: BrainMap.graph(from: one)))
    }

    func testLearnedWords() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = 1_700_000_000.0 + 30 * 86_400 // 14 Dec 2023
        XCTAssertEqual(BrainMap.learnedWords(now - 3600, now: now, calendar: cal), "Learned today")
        XCTAssertEqual(BrainMap.learnedWords(now - 86_400, now: now, calendar: cal), "Learned yesterday")
        XCTAssertEqual(BrainMap.learnedWords(now - 3 * 86_400, now: now, calendar: cal), "Learned 3 days ago")
        XCTAssertEqual(BrainMap.learnedWords(1_700_000_000, now: now, calendar: cal), "Learned on 14 Nov")
        XCTAssertEqual(BrainMap.learnedWords(1_600_000_000, now: now, calendar: cal), "Learned on 13 Sep 2020")
        XCTAssertEqual(BrainMap.learnedWords(nil, now: now, calendar: cal), "")
        XCTAssertEqual(BrainMap.learnedWords(0, now: now, calendar: cal), "")
    }

    func testSheet() {
        let g = BrainMap.graph(from: sample())
        let s = BrainMap.sheet(for: "a", graph: g, kinds: ["person": "People you know"], now: 1_700_000_100)
        XCTAssertEqual(s?.kind, "People you know")
        XCTAssertEqual(s?.details, ["Sister"])
        XCTAssertEqual(s?.linked.map { $0.id }, ["me"])
        let b = BrainMap.sheet(for: "b", graph: g, kinds: [:], now: 1_700_000_100)
        XCTAssertEqual(b?.kind, "Places")
        XCTAssertEqual(b?.details, ["Home town", "Lives here"])
        XCTAssertNil(BrainMap.sheet(for: "nope", graph: g, kinds: [:], now: 0))
    }

    func testLinkedAreCappedAndHeaviestFirst() {
        var nodes: [[String: Any]] = [["id": "hub", "kind": "project", "label": "Hub"]]
        var edges: [[String: Any]] = []
        for i in 0..<12 {
            nodes.append(["id": "n\(i)", "kind": "chat", "label": "N\(i)", "weight": i])
            edges.append(["a": "hub", "b": "n\(i)"])
        }
        let g = BrainMap.graph(from: ["nodes": nodes, "edges": edges])
        let s = BrainMap.sheet(for: "hub", graph: g, kinds: [:], now: 0)
        XCTAssertEqual(s?.linked.count, 8)
        XCTAssertEqual(s?.linked.first?.id, "n11")
    }

    func testMatchIds() {
        let g = BrainMap.graph(from: sample())
        XCTAssertNil(BrainMap.matchIds("  ", graph: g))
        XCTAssertEqual(BrainMap.matchIds("ASHA", graph: g), ["a"])
        XCTAssertEqual(BrainMap.matchIds("lives", graph: g), ["b"])
        XCTAssertEqual(BrainMap.matchIds("sister", graph: g), ["a"])
        XCTAssertEqual(BrainMap.matchIds("zzzz", graph: g), [])
    }

    func testLayoutIsSteadyAndInsideTheBox() {
        let g = BrainMap.graph(from: sample())
        let one = BrainMap.layout(g)
        let two = BrainMap.layout(g)
        XCTAssertEqual(one, two)
        XCTAssertEqual(one.count, g.nodes.count)
        XCTAssertEqual(one["me"], BrainMapPoint(x: 0, y: 0))
        for p in one.values { XCTAssertLessThanOrEqual((p.x * p.x + p.y * p.y).squareRoot(), 1.0000001) }
        XCTAssertNotEqual(one["a"], BrainMap.layout(g, look: .galaxy)["a"])
        XCTAssertEqual(BrainMap.layout(.empty).count, 0)
    }

    func testNearestAndZoom() {
        let pos = ["a": BrainMapPoint(x: 0.5, y: 0), "b": BrainMapPoint(x: -0.5, y: 0)]
        XCTAssertEqual(BrainMap.nearest(to: BrainMapPoint(x: 0.45, y: 0.02), in: pos, maxDistance: 0.1), "a")
        XCTAssertNil(BrainMap.nearest(to: BrainMapPoint(x: 0, y: 0.9), in: pos, maxDistance: 0.1))
        XCTAssertEqual(BrainMap.clampZoom(100), 8)
        XCTAssertEqual(BrainMap.clampZoom(0.01), 0.5)
        XCTAssertEqual(BrainMap.clampZoom(.nan), 1)
    }
}

final class BrainImportTests: XCTestCase {
    func testStatusParsing() {
        let s = BrainImportStatus(json: ["state": "reading", "file": "x.zip", "size": 2048, "done": 5, "total": 20, "eta": 150])
        XCTAssertEqual(s?.reading, true)
        XCTAssertEqual(s?.percent, 25)
        XCTAssertEqual(s?.readingText, "5 of 20 chats read. About 3 minutes left.")
        XCTAssertNil(BrainImportStatus(json: ["x": 1]))
        XCTAssertNil(BrainImportStatus(json: nil))
        XCTAssertEqual(BrainImportStatus(json: ["state": "idle"])?.percent, 0)
    }

    func testWords() {
        XCTAssertEqual(BrainImportText.left(nil), "")
        XCTAssertEqual(BrainImportText.left(20), " Less than a minute left.")
        XCTAssertEqual(BrainImportText.left(60), " About 1 minute left.")
        XCTAssertEqual(BrainImportText.count(1234567), "1,234,567")
        XCTAssertEqual(BrainImportText.count(12), "12")
        let r = BrainImportStatus(json: ["state": "review", "found": 1200])
        XCTAssertEqual(r?.reviewText, "Atlas found 1,200 things. Check them in Settings, Brain on the laptop before they're kept.")
        XCTAssertEqual(BrainImportText.size(500), "500 B")
        XCTAssertEqual(BrainImportText.size(2048), "2 KB")
    }

    func testUploadAnswers() {
        XCTAssertNil(BrainImportText.uploadError(code: 200, body: ["state": "reading"]))
        XCTAssertEqual(BrainImportText.uploadError(code: 401, body: nil), "Sign in again, then try.")
        XCTAssertEqual(BrainImportText.uploadError(code: 400, body: ["error": "Not a chat export."]), "Not a chat export.")
        XCTAssertEqual(BrainImportText.uploadError(code: 200, body: ["nope": 1]), "The laptop didn't take it.")
        XCTAssertEqual(BrainImportText.mime(forFile: "Export.ZIP"), "application/zip")
        XCTAssertEqual(BrainImportText.mime(forFile: "a.json"), "application/json")
    }

    func testImportRequest() {
        let acct = LaptopAccount(base: URL(string: "https://laptop.example")!, token: "t")
        let req = AtlasAPI.importRequest(account: acct, fileName: "my export.zip")
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.value(forHTTPHeaderField: "X-Atlas-Name"), "my%20export.zip")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Content-Type"), "application/zip")
        XCTAssertTrue(req.url?.path.hasSuffix("/api/import") ?? false)
    }
}
