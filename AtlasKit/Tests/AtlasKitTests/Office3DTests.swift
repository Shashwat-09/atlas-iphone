import XCTest
@testable import AtlasKit

final class Office3DTests: XCTestCase {
    func testDesksFollowThePlan() {
        XCTAssertEqual(Office3D.desks.count, 18)
        XCTAssertEqual(Office3D.desks[0].key, "desk-0")
        XCTAssertEqual(Office3D.desks[0].room, "workspace")
        XCTAssertEqual(Office3D.desks[0].z, -10.2 + 0.78, accuracy: 1e-9)
        XCTAssertEqual(Office3D.desks[14].deskX, 14.4, accuracy: 1e-9)
        XCTAssertEqual(Office3D.desks[17].room, "office2")
        XCTAssertTrue(Office3D.desks[3].open)
        XCTAssertFalse(Office3D.desks[15].open)
        XCTAssertEqual(Set(Office3D.desks.map { $0.key }).count, 18)
    }

    func testAlongTurnsWithTheDesk() {
        let p = Office3D.along(x: 10, z: 5, rot: 0, a: 1, b: 2)
        XCTAssertEqual(p.x, 11, accuracy: 1e-9)
        XCTAssertEqual(p.z, 7, accuracy: 1e-9)
        let q = Office3D.along(x: 10, z: 5, rot: Double.pi / 2, a: 0, b: 1)
        XCTAssertEqual(q.x, 11, accuracy: 1e-9)
        XCTAssertEqual(q.z, 5, accuracy: 1e-9)
    }

    func testWallPiecesLeaveDoorways() {
        let w = Office3D.Wall(ax: 0, az: 0, bx: 10, bz: 0, gaps: [(4, 6)], h: 2, glass: false, outer: false)
        let p = Office3D.pieces(of: w)
        XCTAssertEqual(p.count, 2)
        XCTAssertEqual(p[0].length, 4, accuracy: 1e-9)
        XCTAssertEqual(p[0].cx, 2, accuracy: 1e-9)
        XCTAssertEqual(p[1].cx, 8, accuracy: 1e-9)
        XCTAssertTrue(p[0].alongX)
        XCTAssertFalse(Office3D.pieces(of: Office3D.Wall(ax: 0, az: 0, bx: 0, bz: 5, gaps: [], h: 1, glass: false, outer: false))[0].alongX)
        for wall in Office3D.walls { XCTAssertFalse(Office3D.pieces(of: wall).isEmpty) }
    }

    func testLooksAreStableAndInRange() {
        XCTAssertEqual(Office3D.lookFor("abc"), Office3D.lookFor("abc"))
        XCTAssertNotEqual(Office3D.lookFor("abc"), Office3D.lookFor("session-77"))
        for id in ["a", "b", "session-9", "☃", ""] {
            let l = Office3D.lookFor(id)
            XCTAssertTrue(Office3D.skins.contains(l.skin))
            XCTAssertTrue(Office3D.shirts.contains(l.shirt))
            XCTAssertTrue((0..<4).contains(l.style))
        }
        XCTAssertEqual(Office3D.hash(""), 2166136261)
    }

    func testPoseByState() {
        XCTAssertEqual(Office3D.pose(for: .working), .type)
        XCTAssertEqual(Office3D.pose(for: .waiting), .wait)
        XCTAssertEqual(Office3D.pose(for: .quiet), .doze)
        XCTAssertEqual(Office3D.pose(for: .done), .sit)
    }

    func testTypingAnglesAndStillness() {
        let a = Office3D.angles(.type, time: 5, phase: 0.3, seat: 0.5, still: true)
        XCTAssertEqual(a.armLx, -1.25, accuracy: 1e-9)
        XCTAssertEqual(a.legLx, -1.42, accuracy: 1e-9)
        XCTAssertEqual(a.bodyY, 0.5 - 0.78 + 0.02, accuracy: 1e-9)
        XCTAssertEqual(Office3D.angles(.wait, time: 1, phase: 0, seat: 0.5, still: true).armRx, -0.3, accuracy: 1e-9)
        let moving = Office3D.angles(.type, time: 0.1, phase: 0, seat: 0.5, still: false)
        XCTAssertNotEqual(moving.armLx, -1.25)
        XCTAssertEqual(Office3D.angles(.stand, time: 0, phase: 0, seat: 0, still: true).bodyY, 0)
    }

    func testScreens() {
        XCTAssertEqual(Office3D.screenHex(.wait), "#ff9f0a")
        XCTAssertEqual(Office3D.screenGlow(.code, time: 3, still: false), 1)
        XCTAssertEqual(Office3D.screenGlow(.wait, time: 3, still: true), 1)
        let g = Office3D.screenGlow(.wait, time: 0.31, still: false)
        XCTAssertTrue(g >= 0.5 && g <= 1)
        XCTAssertEqual(Office3D.markerHex(.waiting), "#ff9f0a")
        XCTAssertNil(Office3D.markerHex(.working))
    }

    func testCameraStaysInItsLimits() {
        var o = Office3D.Orbit(aspect: 0.5)
        XCTAssertTrue(o.distance > 0 && o.distance == o.fit)
        o.drag(dx: 100000, dy: 100000)
        XCTAssertEqual(o.azimuth, Office3D.Orbit.minAzimuth, accuracy: 1e-9)
        XCTAssertEqual(o.polar, Office3D.Orbit.minPolar, accuracy: 1e-9)
        o.drag(dx: -100000, dy: -100000)
        XCTAssertEqual(o.azimuth, Office3D.Orbit.maxAzimuth, accuracy: 1e-9)
        XCTAssertEqual(o.polar, Office3D.Orbit.maxPolar, accuracy: 1e-9)
        o.zoom(by: 1000)
        XCTAssertEqual(o.distance, o.fit * 0.3, accuracy: 1e-9)
        o.zoom(by: 0.0001)
        XCTAssertEqual(o.distance, o.fit * 1.3, accuracy: 1e-9)
        let before = o.distance
        o.zoom(by: 0)
        XCTAssertEqual(o.distance, before)
        XCTAssertTrue(o.position.y > 0)
    }

    func testNarrowerScreenNeedsNoLessDistanceThanItsFitRule() {
        let wide = Office3D.Orbit(aspect: 2.0)
        let narrow = Office3D.Orbit(aspect: 0.5)
        XCTAssertTrue(wide.fit > 0 && narrow.fit > 0)
        XCTAssertTrue(narrow.polar < wide.polar)
    }

    func testPickTakesTheNearestWithinRadius() {
        let c: [(x: Double, y: Double, depth: Double)?] = [(100, 100, 5), nil, (130, 100, 5)]
        XCTAssertEqual(Office3D.pick(tap: (x: 128, y: 100), candidates: c, radius: 40), 2)
        XCTAssertEqual(Office3D.pick(tap: (x: 105, y: 100), candidates: c, radius: 40), 0)
        XCTAssertNil(Office3D.pick(tap: (x: 300, y: 300), candidates: c, radius: 40))
        let tie: [(x: Double, y: Double, depth: Double)?] = [(100, 100, 9), (100, 100, 3)]
        XCTAssertEqual(Office3D.pick(tap: (x: 100, y: 100), candidates: tie, radius: 40), 1)
    }

    func testPaceAndSky() {
        XCTAssertTrue(Office3D.shouldAnimate(visible: true, active: true, reduceMotion: false))
        XCTAssertFalse(Office3D.shouldAnimate(visible: false, active: true, reduceMotion: false))
        XCTAssertFalse(Office3D.shouldAnimate(visible: true, active: false, reduceMotion: false))
        XCTAssertFalse(Office3D.shouldAnimate(visible: true, active: true, reduceMotion: true))
        XCTAssertNotEqual(Office3D.sky(dark: true).background, Office3D.sky(dark: false).background)
    }
}
