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

    // MARK: the full building

    func testCameraOpensLikeTheDesktopOverview() {
        let narrow = Office3D.Orbit(aspect: 0.46)
        XCTAssertEqual(narrow.azimuth, 0.5)
        XCTAssertEqual(narrow.polar, 0.58)
        XCTAssertEqual(Office3D.Orbit(aspect: 1.6).polar, 0.84)
        XCTAssertEqual(Office3D.Orbit.target.x, 0.5)
        // the fitted distance shows the whole building, a little nearer does not
        for aspect in [0.46, 0.75, 1.6] {
            let o = Office3D.Orbit(aspect: aspect)
            XCTAssertTrue(Office3D.Orbit.fits(distance: o.fit, azimuth: o.azimuth, polar: o.polar, aspect: aspect))
            XCTAssertFalse(Office3D.Orbit.fits(distance: o.fit * 0.97, azimuth: o.azimuth, polar: o.polar, aspect: aspect))
        }
        XCTAssertTrue(Office3D.Orbit(aspect: 0.46).fit > 40)
    }

    func testWindowsOnTheTallOuterWallsOnly() {
        let tall = Office3D.walls.filter { $0.outer && $0.h > 1 }
        XCTAssertEqual(tall.count, 2)
        for w in tall { XCTAssertTrue(Office3D.windows(of: w).count >= 6) }
        for w in Office3D.walls where !(w.outer && w.h > 1) { XCTAssertTrue(Office3D.windows(of: w).isEmpty) }
        // the back wall's windows sit just inside it
        let back = Office3D.windows(of: Office3D.walls[0])
        XCTAssertEqual(back[0].z, -12 + 0.16, accuracy: 1e-9)
        XCTAssertEqual(back[0].x, -18 + 1.4, accuracy: 1e-9)
    }

    func testEverySpotCanBeReachedFromTheFrontDoor() {
        let g = Office3D.makeGrid()
        let spots = Office3D.deskSpots + Office3D.boardSeats + [Office3D.atlasSpot] + Office3D.loungeSpots
            + Office3D.kitchenSpots + Office3D.gameSpots + Office3D.standSpots
        for s in spots {
            let p = g.path(from: (x: Office3D.doorOut.x, z: Office3D.doorOut.z), to: (x: s.x, z: s.z))
            XCTAssertTrue(p.count >= 2, "no way to \(s.key)")
            XCTAssertEqual(p.last?.x ?? 0, s.x, accuracy: 1e-9)
            XCTAssertEqual(p.last?.z ?? 0, s.z, accuracy: 1e-9)
        }
    }

    func testPathsGoThroughDoorways() {
        let g = Office3D.makeGrid()
        // workspace to the kitchen: out through a doorway into the hall, then in through the kitchen's
        let p = g.path(from: (x: 8, z: -8), to: (x: -16.4, z: 3.4))
        XCTAssertTrue(p.count >= 3)
        // no straight stretch of the path crosses the wall between the workspace and the hall (z = -2) outside its gaps
        var prev = (x: 8.0, z: -8.0)
        for q in p {
            if (prev.z < -2.2 && q.z > -1.8) || (prev.z > -1.8 && q.z < -2.2) {
                let t = (-2 - prev.z) / (q.z - prev.z)
                let x = prev.x + (q.x - prev.x) * t
                let inGap = (x > 0.6 && x < 2.6) || (x > 11.6 && x < 13.6) || (x > -6.8 && x < -5.2) || (x > -14.4 && x < -13.0)
                XCTAssertTrue(inGap, "crossed the wall at x=\(x)")
            }
            prev = q
        }
        XCTAssertTrue(g.isFree(x: 8, z: -2.5))
        XCTAssertFalse(g.isFree(x: 7.0, z: 6.5))   // the pool table
        XCTAssertFalse(g.isFree(x: -6, z: -7))     // the boardroom table
    }

    func testDeskAssignmentAndLimits() {
        let crowd = OfficeCrowd()
        let actors = (0..<30).map { OfficeActor(id: "s\($0)", state: .working, place: .desk, screen: .code) }
        crowd.setCast(actors, reduced: false)
        XCTAssertEqual(crowd.people.count, OfficeCrowd.maxPeople + 1)   // plus Atlas
        XCTAssertEqual(OfficeCrowd.maxPeople, 24)
        let first = crowd.people["s0"]!
        XCTAssertEqual(first.spot?.key, "desk-0")
        XCTAssertEqual(crowd.pose(of: first), .type)
        // the 19th has no desk and stands
        XCTAssertEqual(crowd.people["s18"]?.spot?.key.hasPrefix("stand"), true)
        XCTAssertEqual(crowd.pose(of: crowd.people["s18"]!), .stand)
        XCTAssertEqual(crowd.screens[0], .code)
        XCTAssertTrue(crowd.lit[0])
        XCTAssertEqual(crowd.screens.count, Office3D.desks.count)
    }

    func testPlacesByState() {
        XCTAssertEqual(OfficeActor.place(for: .working, id: "a", lastEventAt: 5), .desk)
        XCTAssertEqual(OfficeActor.place(for: .quiet, id: "a", lastEventAt: 5), .desk)
        XCTAssertEqual(OfficeActor.place(for: .waiting, id: "a", lastEventAt: 5), .boardroom)
        XCTAssertEqual(OfficeActor.place(for: .done, id: "a", lastEventAt: 5), .out)
        let free = OfficeActor.place(for: .idle, id: "a", lastEventAt: 5.9)
        XCTAssertTrue([.lounge, .kitchen, .games].contains(free))
        XCTAssertEqual(free, OfficeActor.place(for: .idle, id: "a", lastEventAt: 5.1))
    }

    func testPeopleWalkBetweenRoomsAndSettle() {
        let crowd = OfficeCrowd()
        crowd.setCast([OfficeActor(id: "ann", state: .working, place: .desk, screen: .term)], reduced: false)
        let ann = crowd.people["ann"]!
        XCTAssertTrue(ann.arrived)            // there when the office opened
        XCTAssertEqual(ann.x, Office3D.deskSpots[0].x, accuracy: 1e-9)
        // she now needs you: she gets up and walks to the boardroom
        crowd.setCast([OfficeActor(id: "ann", state: .waiting, place: .boardroom, screen: .wait)], reduced: false)
        XCTAssertFalse(ann.arrived)
        XCTAssertEqual(crowd.pose(of: ann), .walk)
        XCTAssertTrue(crowd.walking)
        var t = 0.0
        while crowd.walking && t < 120 { crowd.step(dt: 0.05, still: false); t += 0.05 }
        XCTAssertTrue(ann.arrived)
        XCTAssertEqual(ann.spot?.room, "boardroom")
        XCTAssertEqual(crowd.pose(of: ann), .wait)
        XCTAssertTrue(t > 5 && t < 60)
        // Atlas turns to face her
        crowd.step(dt: 5, still: false)
        let face = atan2(ann.x - crowd.atlas.x, ann.z - crowd.atlas.z)
        XCTAssertEqual(sin(crowd.atlas.rot), sin(face), accuracy: 0.01)
        XCTAssertEqual(cos(crowd.atlas.rot), cos(face), accuracy: 0.01)
        XCTAssertEqual(crowd.pose(of: crowd.atlas), .host)
        // her desk's monitor goes back to the idle picture while she is away
        XCTAssertEqual(crowd.screens[0], .idle)
        // done: she walks out of the front door and is gone
        crowd.setCast([OfficeActor(id: "ann", state: .done, place: .out, screen: .done)], reduced: false)
        t = 0
        while crowd.walking && t < 120 { crowd.step(dt: 0.05, still: false); t += 0.05 }
        XCTAssertTrue(ann.gone)
        crowd.setCast([], reduced: false)
        XCTAssertNil(crowd.people["ann"])
    }

    func testReducedMotionPlacesPeopleAtOnce() {
        let crowd = OfficeCrowd()
        crowd.setCast([OfficeActor(id: "bo", state: .working, place: .desk, screen: .code)], reduced: true)
        crowd.setCast([OfficeActor(id: "bo", state: .idle, place: .games, screen: .idle)], reduced: true)
        let bo = crowd.people["bo"]!
        XCTAssertTrue(bo.arrived)
        XCTAssertFalse(crowd.walking)
        XCTAssertEqual(bo.spot?.room, "games")
        crowd.setCast([], reduced: true)
        XCTAssertNil(crowd.people["bo"])
    }

    func testNewcomersWalkInFromTheDoor() {
        let crowd = OfficeCrowd()
        crowd.setCast([], reduced: false)
        crowd.setCast([OfficeActor(id: "cy", state: .working, place: .desk, screen: .code)], reduced: false)
        let cy = crowd.people["cy"]!
        XCTAssertEqual(cy.x, Office3D.doorOut.x, accuracy: 1e-9)
        XCTAssertFalse(cy.arrived)
        XCTAssertFalse(cy.path.isEmpty)
    }

    func testMorePosesMove() {
        let walk = Office3D.angles(.walk, time: 0.2, phase: 0, seat: 0, still: false)
        XCTAssertNotEqual(walk.legLx, 0)
        XCTAssertEqual(walk.legLx, -walk.legRx, accuracy: 1e-9)
        XCTAssertEqual(walk.bodyY, abs(cos(0.2 * 9)) * 0.04, accuracy: 1e-9)
        XCTAssertEqual(Office3D.angles(.host, time: 0, phase: 0, seat: 0, still: true).armRz, -0.2, accuracy: 1e-9)
        XCTAssertEqual(Office3D.angles(.play, time: 0, phase: 0, seat: 0, still: true).torsoX, 0.3, accuracy: 1e-9)
        XCTAssertEqual(Office3D.angles(.coffee, time: 0, phase: 0, seat: 0, still: true).armRz, 0.25, accuracy: 1e-9)
        XCTAssertEqual(Office3D.angles(.sit, time: 0, phase: 0, seat: 0.45, still: true).bodyY, 0.45 - 0.78 + 0.02, accuracy: 1e-9)
        XCTAssertEqual(Office3D.angles(.coffee, time: 0, phase: 0, seat: 0.45, still: true).bodyY, 0, accuracy: 1e-9)
    }

    func testSceneryIsStableAndClearOfThePath() {
        XCTAssertEqual(OfficeScenery.trees, OfficeScenery.trees)
        XCTAssertTrue(OfficeScenery.trees.count > 100 && OfficeScenery.trees.count <= 159)
        for t in OfficeScenery.trees where t.scale < 1.7 && t.turns != [0, 0, 0] {
            XCTAssertFalse(abs(t.z + 0.5) < 3.5 && t.x > 18 && t.x < 34)
        }
        XCTAssertEqual(OfficeScenery.nightPools.count, 5 + 8 + 3)
        XCTAssertTrue(OfficeScenery.bushes.count > 15)
        XCTAssertTrue(OfficeScenery.bushes.allSatisfy { $0.x != 18.9 || abs($0.z + 0.5) > 2.5 })
    }

    func testAtlasLooksLikeAtlas() {
        XCTAssertEqual(Office3D.atlasLook.shirt, "#26305e")
        XCTAssertEqual(Office3D.atlasRingHex, "#8b9cff")
        XCTAssertEqual(Office3D.atlasSpot.room, "boardroom")
        XCTAssertEqual(Office3D.boardSeats.count, 9)
        XCTAssertEqual(Office3D.loungeSpots.count + Office3D.kitchenSpots.count + Office3D.gameSpots.count, 23)
    }
}
