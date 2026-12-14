import XCTest
@testable import AtlasKit

final class Brain3DTests: XCTestCase {
    private func node(_ id: String, _ kind: String, weight: Double = 1, learned: Double? = nil) -> BrainMapNode {
        return BrainMapNode(id: id, kind: kind, label: id, detail: "", details: [], learnedAt: learned, weight: weight)
    }

    private func graph() -> BrainMapGraph {
        var nodes = [node("me", "you", weight: 5)]
        for i in 0..<6 { nodes.append(node("p\(i)", "person", weight: Double(i + 1), learned: Double(1000 + i))) }
        for i in 0..<4 { nodes.append(node("pl\(i)", "place", learned: Double(2000 + i))) }
        nodes.append(node("solo", "music"))
        return BrainMapGraph(nodes: nodes, edges: [])
    }

    func testSeededAndHashAreSteady() {
        let a = BrainLayout3D.seeded(7), b = BrainLayout3D.seeded(7)
        for _ in 0..<20 {
            let v = a()
            XCTAssertEqual(v, b())
            XCTAssertTrue(v > 0 && v < 1)
        }
        XCTAssertEqual(BrainLayout3D.hash("abc"), BrainLayout3D.hash("abc"))
        XCTAssertNotEqual(BrainLayout3D.hash("abc"), BrainLayout3D.hash("abd"))
        XCTAssertEqual(BrainLayout3D.hash(""), 2_166_136_261)
    }

    func testBrainShape() {
        XCTAssertTrue(BrainLayout3D.insideBrain(BrainLayout3D.youLiving))
        XCTAssertFalse(BrainLayout3D.insideBrain(BrainV3(5, 5, 5)))
        XCTAssertFalse(BrainLayout3D.insideBrain(BrainV3(0, 0.9, 0))) // the gap between the hemispheres
        let t = BrainLayout3D.brainTissue(count: 400)
        XCTAssertEqual(t.points.count, 400)
        XCTAssertEqual(t.colours.count, 400)
        XCTAssertEqual(t, BrainLayout3D.brainTissue(count: 400))
    }

    func testLivingLayoutPutsKindsInTheirRegions() {
        let pos = BrainLayout3D.livingLayout(graph().nodes)
        XCTAssertEqual(pos.count, 12)
        XCTAssertEqual(pos["me"], BrainLayout3D.youLiving)
        let c = BrainLayout3D.regions["person"]!
        for i in 0..<6 {
            let p = pos["p\(i)"]!
            let d = ((p.x - c.x) * (p.x - c.x) + (p.y - c.y) * (p.y - c.y) + (p.z - c.z) * (p.z - c.z)).squareRoot()
            XCTAssertLessThan(d, 0.5)
        }
        XCTAssertEqual(pos["solo"], BrainLayout3D.regions["music"])
        XCTAssertEqual(pos, BrainLayout3D.livingLayout(graph().nodes))
    }

    func testGalaxyLayoutNewestNearestTheCore() {
        let pos = BrainLayout3D.galaxyLayout(graph().nodes)
        XCTAssertEqual(pos["me"], BrainV3(0, 0, 0))
        func r(_ id: String) -> Double { let p = pos[id]!; return (p.x * p.x + p.z * p.z).squareRoot() }
        XCTAssertLessThan(r("p5"), r("p0")) // p5 was learned last
        XCTAssertLessThan(r("pl3"), r("pl0"))
        for n in graph().nodes { XCTAssertLessThanOrEqual(abs(pos[n.id]!.y), 0.06) }
        XCTAssertNotEqual(pos["p0"], BrainLayout3D.livingLayout(graph().nodes)["p0"])
    }

    func testDustAndCameraAndSizes() {
        let d = BrainLayout3D.galaxyDust(count: 300)
        XCTAssertEqual(d.points.count, 300)
        XCTAssertEqual(d.colours.count, 300)
        XCTAssertEqual(BrainLayout3D.galaxyDust(count: 0).points.count, 0)
        XCTAssertEqual(BrainLayout3D.clampDist(1000, look: .brain), 3.75 * 1.9, accuracy: 0.0001)
        XCTAssertEqual(BrainLayout3D.clampDist(0, look: .galaxy), 9.6 * 0.45, accuracy: 0.0001)
        XCTAssertEqual(BrainLayout3D.clampDist(.nan, look: .galaxy), 9.6)
        XCTAssertEqual(BrainLayout3D.clampPhi(0), 0.25)
        XCTAssertGreaterThan(BrainLayout3D.nodeSize(kind: "you", weight: 1), BrainLayout3D.nodeSize(kind: "person", weight: 9))
        XCTAssertGreaterThan(BrainLayout3D.nodeSize(kind: "person", weight: 9), BrainLayout3D.nodeSize(kind: "person", weight: 1))
        XCTAssertEqual(BrainLayout3D.rgb("#ffffff"), BrainRGB(r: 1, g: 1, b: 1))
        XCTAssertEqual(BrainLayout3D.layout(graph(), look: .brain).count, BrainLayout3D.layout(graph(), look: .galaxy).count)
    }
}
