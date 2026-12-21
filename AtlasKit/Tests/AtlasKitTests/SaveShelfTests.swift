import XCTest
@testable import AtlasKit

final class SaveShelfTests: XCTestCase {
    func save(_ id: Int, at: Double, title: String = "T", cover: Bool = true, state: String = "") -> SaveBrief {
        return SaveBrief(json: ["id": id, "title": title, "kind": "reel", "saved_at": at, "cover": cover, "state": state,
                                "status": "ready"])!
    }

    /// The index after everything in the plan was fetched and deleted.
    func apply(_ p: SaveShelfPlan, _ items: [SaveBrief], _ kept: [Int: KeptSave], coverBytes: Int = 50_000) -> [Int: KeptSave] {
        var out = kept
        for id in p.drop { out[id] = nil }
        for id in p.dropCovers { out[id]?.cover = "" }
        for b in items where p.details.contains(b.id) {
            out[b.id, default: KeptSave()].detail = SaveShelf.detailStamp(b)
            out[b.id, default: KeptSave()].detailBytes = 2_000
        }
        for b in items where p.covers.contains(b.id) {
            out[b.id, default: KeptSave()].cover = SaveShelf.coverStamp(b)
            out[b.id, default: KeptSave()].coverBytes = coverBytes
        }
        return out
    }

    func testFetchesNewestFirstThenNothing() {
        let items = [save(1, at: 10), save(2, at: 30), save(3, at: 20, cover: false)]
        let p = SaveShelf.plan(items: items, kept: [:])
        XCTAssertEqual(p.details, [2, 3, 1])
        XCTAssertEqual(p.covers, [2, 1])
        XCTAssertEqual(SaveShelf.plan(items: items, kept: apply(p, items, [:])), SaveShelfPlan())
    }

    func testOnlyWhatChangedIsFetchedAgain() {
        let items = [save(1, at: 10), save(2, at: 30)]
        let kept = apply(SaveShelf.plan(items: items, kept: [:]), items, [:])
        let done = SaveShelf.plan(items: [save(1, at: 10, state: "done"), items[1]], kept: kept)
        XCTAssertEqual(done.details, [1])
        XCTAssertEqual(done.covers, [])
        let renamed = SaveShelf.plan(items: [save(1, at: 10, title: "New"), items[1]], kept: kept)
        XCTAssertEqual(renamed.details, [1])
        XCTAssertEqual(renamed.covers, [1])
    }

    func testGoneAndOldItemsAreDropped() {
        let items = (1...5).map { save($0, at: Double($0)) }
        let kept = apply(SaveShelf.plan(items: items, kept: [:]), items, [:])
        XCTAssertEqual(SaveShelf.plan(items: Array(items.dropFirst()), kept: kept).drop, [1])
        XCTAssertEqual(SaveShelf.plan(items: items, kept: kept, limit: 3).drop, [1, 2])
        XCTAssertEqual(SaveShelf.plan(items: [], kept: kept).drop, [1, 2, 3, 4, 5])
    }

    func testCoverGone() {
        let kept = apply(SaveShelf.plan(items: [save(1, at: 1)], kept: [:]), [save(1, at: 1)], [:])
        XCTAssertEqual(SaveShelf.plan(items: [save(1, at: 1, cover: false)], kept: kept).dropCovers, [1])
    }

    func testSizeCapDropsTheOldestCoversAndSettles() {
        let items = (1...5).map { save($0, at: Double($0)) }
        var kept = apply(SaveShelf.plan(items: items, kept: [:]), items, [:], coverBytes: 100_000)
        let p = SaveShelf.plan(items: items, kept: kept, maxBytes: 330_000)
        XCTAssertEqual(p.dropCovers, [2, 1])
        kept = apply(p, items, kept)
        // Not fetched again and again.
        XCTAssertEqual(SaveShelf.plan(items: items, kept: kept, maxBytes: 330_000), SaveShelfPlan())
    }

    func testStampsAreTheSameOnEveryLaunch() {
        XCTAssertEqual(SaveShelf.hash("atlas"), SaveShelf.hash("atlas"))
        XCTAssertEqual(SaveShelf.hash(""), "cbf29ce484222325")
    }

    func testCoverSize() {
        XCTAssertEqual(SaveShelf.longSide(width: 1080, height: 1920), 1067)
        XCTAssertEqual(SaveShelf.longSide(width: 1920, height: 1080), 600)
        XCTAssertEqual(SaveShelf.longSide(width: 300, height: 200), 300)
        XCTAssertEqual(SaveShelf.longSide(width: 600, height: 6000), 1200)
        XCTAssertEqual(SaveShelf.longSide(width: 0, height: 0), 600)
    }

    func testIndexRoundTrip() throws {
        let kept = [7: KeptSave(detail: "a", cover: "b", detailBytes: 1, coverBytes: 2)]
        XCTAssertEqual(SaveShelf.decode(try XCTUnwrap(SaveShelf.encode(kept))), kept)
        XCTAssertEqual(SaveShelf.decode(Data("x".utf8)), [:])
    }
}
