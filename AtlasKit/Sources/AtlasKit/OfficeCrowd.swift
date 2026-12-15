import Foundation

/// Where an agent is in the 3D Office. Ported from apps/island/src/office/cast.ts and engine.ts: working agents sit at
/// a desk, one that needs you waits in the boardroom, a free one is in the lounge, at the coffee bar or in the game
/// room, a finished one walks out of the front door.
public enum OfficePlace: String, Equatable {
    case desk, boardroom, lounge, kitchen, games, out
}

public struct OfficeActor: Equatable {
    public var id: String
    public var state: OfficeDeskState
    public var place: OfficePlace
    /// What the monitor shows while at a desk.
    public var screen: OfficeScreen

    public init(id: String, state: OfficeDeskState, place: OfficePlace, screen: OfficeScreen) {
        self.id = id
        self.state = state
        self.place = place
        self.screen = screen
    }

    /// Where a free person goes. Tied to their last real event, so it changes only when something happened.
    public static func freePlace(id: String, lastEventAt: Double) -> OfficePlace {
        let free: [OfficePlace] = [.lounge, .kitchen, .games]
        return free[Int(Office3D.hash("\(id):\(Int(lastEventAt.rounded(.down)))")) % free.count]
    }

    public static func place(for state: OfficeDeskState, id: String, lastEventAt: Double) -> OfficePlace {
        switch state {
        case .working, .helping, .quiet: return .desk
        case .waiting: return .boardroom
        case .done: return .out
        case .idle: return freePlace(id: id, lastEventAt: lastEventAt)
        }
    }

    public init(desk: OfficeDesk) {
        self.init(id: desk.id, state: desk.state,
                  place: OfficeActor.place(for: desk.state, id: desk.id, lastEventAt: desk.agent.lastEventAt),
                  screen: OfficeLogic.onScreen(desk))
    }
}

/// Everyone in the building: where they stand, where they are walking, what each monitor shows. No SceneKit.
public final class OfficeCrowd {
    public static let atlasID = "__atlas"
    /// 18 desks and 6 standing places; more agents than that are not drawn.
    public static let maxPeople = Office3D.deskSpots.count + Office3D.standSpots.count
    static let walkSpeed = 1.8

    public final class Person {
        public let id: String
        public var x: Double, z: Double, rot: Double
        public fileprivate(set) var path: [(x: Double, z: Double)] = []
        public fileprivate(set) var spot: Office3D.Spot?
        public fileprivate(set) var arrived = false
        public fileprivate(set) var leaving = false
        public fileprivate(set) var gone = false
        public fileprivate(set) var actor: OfficeActor?
        public let phase: Double
        public let scale: Double

        init(id: String, x: Double, z: Double, rot: Double, phase: Double, scale: Double) {
            self.id = id; self.x = x; self.z = z; self.rot = rot; self.phase = phase; self.scale = scale
        }
    }

    public private(set) var people: [String: Person] = [:]
    /// Insertion order, so Atlas picks the same waiting person every time.
    public private(set) var order: [String] = []
    /// What each desk's monitor shows, in `Office3D.desks` order.
    public private(set) var screens: [OfficeScreen] = Array(repeating: .off, count: Office3D.desks.count)
    /// Which desks have somebody at work (their screen throws light on the desk at night).
    public private(set) var lit: [Bool] = Array(repeating: false, count: Office3D.desks.count)

    private let grid: Office3D.Grid
    private var deskOf: [String: Int] = [:]
    private var taken: [String: String] = [:]
    private var firstCast = true

    public init(grid: Office3D.Grid = Office3D.makeGrid()) {
        self.grid = grid
        let a = Office3D.atlasSpot
        let p = Person(id: OfficeCrowd.atlasID, x: a.x, z: a.z, rot: a.face + Double.pi, phase: 0, scale: 1.04)
        p.spot = a
        p.arrived = true
        people[p.id] = p
        order.append(p.id)
    }

    public var atlas: Person { people[OfficeCrowd.atlasID]! }

    /// Someone is on their way somewhere.
    public var walking: Bool { people.values.contains { !$0.path.isEmpty } }

    // MARK: cast

    /// Tells the crowd who is on the floor now. `reduced`: nobody walks, they are simply at their place.
    public func setCast(_ cast: [OfficeActor], reduced: Bool) {
        let actors = Array(cast.prefix(OfficeCrowd.maxPeople))
        let ids = Set(actors.map { $0.id })
        for id in order where id != OfficeCrowd.atlasID {
            guard let p = people[id], !ids.contains(id) else { continue }
            if !p.leaving { leave(p, reduced: reduced) }
            else {
                // already on its way out (or home): once it is off the floor it is forgotten when it arrives
                p.actor = nil
                deskOf[p.id] = nil
                if p.gone { forget(p) }
            }
        }
        for id in Array(deskOf.keys) where !ids.contains(id) { deskOf[id] = nil }
        for a in actors { giveDesk(a.id) }
        for a in actors {
            var p = people[a.id]
            let instant = p == nil && (firstCast || reduced)
            if p == nil {
                if a.place == .out { continue }
                let np = Person(id: a.id, x: instant ? 0 : Office3D.doorOut.x, z: instant ? 0 : Office3D.doorOut.z,
                                rot: -Double.pi / 2, phase: Double(Office3D.hash(a.id) % 1000) / 100, scale: 1)
                people[a.id] = np
                order.append(a.id)
                p = np
            }
            guard let person = p else { continue }
            let before = person.actor
            person.actor = a
            if person.leaving && a.place != .out {
                person.leaving = false
                person.gone = false
            }
            if before == nil || before?.place != a.place { send(person, a.place, instant: instant, reduced: reduced) }
        }
        firstCast = false
        refreshScreens()
    }

    private func giveDesk(_ id: String) {
        if deskOf[id] != nil { return }
        let used = Set(deskOf.values)
        if let i = (0..<Office3D.desks.count).first(where: { !used.contains($0) }) { deskOf[id] = i }
    }

    private func spotFor(_ p: Person, _ place: OfficePlace) -> Office3D.Spot? {
        func pickFrom(_ list: [Office3D.Spot]) -> Office3D.Spot? {
            let f = list.filter { taken[$0.key] == nil || taken[$0.key] == p.id }
            return f.isEmpty ? nil : f[Int(Office3D.hash(p.id)) % f.count]
        }
        switch place {
        case .desk:
            if let i = deskOf[p.id] { return Office3D.deskSpots[i] }
            return pickFrom(Office3D.standSpots)
        case .boardroom: return pickFrom(Office3D.boardSeats) ?? pickFrom(Office3D.standSpots)
        case .lounge: return pickFrom(Office3D.loungeSpots) ?? pickFrom(Office3D.gameSpots) ?? pickFrom(Office3D.kitchenSpots)
        case .kitchen: return pickFrom(Office3D.kitchenSpots) ?? pickFrom(Office3D.loungeSpots) ?? pickFrom(Office3D.gameSpots)
        case .games: return pickFrom(Office3D.gameSpots) ?? pickFrom(Office3D.loungeSpots) ?? pickFrom(Office3D.kitchenSpots)
        case .out: return nil
        }
    }

    private func send(_ p: Person, _ place: OfficePlace, instant: Bool, reduced: Bool) {
        if let s = p.spot, taken[s.key] == p.id { taken[s.key] = nil }
        p.arrived = false
        if place == .out {
            p.spot = nil
            p.leaving = true
            route(p, Office3D.doorOut.x, Office3D.doorOut.z, instant: instant)
            return
        }
        let spot = spotFor(p, place)
        p.spot = spot
        guard let spot else { p.arrived = true; return }
        if place != .desk || !spot.key.hasPrefix("desk") { taken[spot.key] = p.id }
        route(p, spot.x, spot.z, instant: instant || reduced)
    }

    private func route(_ p: Person, _ x: Double, _ z: Double, instant: Bool) {
        if instant {
            p.x = x; p.z = z
            p.path = []
            arrive(p)
        } else {
            p.path = grid.path(from: (x: p.x, z: p.z), to: (x: x, z: z))
        }
    }

    private func arrive(_ p: Person) {
        p.arrived = true
        if p.leaving {
            p.gone = true
            if p.actor == nil { forget(p) }
            return
        }
        if let s = p.spot { p.rot = s.face + Double.pi }
    }

    private func leave(_ p: Person, reduced: Bool) {
        p.actor = nil
        deskOf[p.id] = nil
        if reduced { forget(p); return }
        send(p, .out, instant: false, reduced: false)
    }

    private func forget(_ p: Person) {
        if let s = p.spot, taken[s.key] == p.id { taken[s.key] = nil }
        people[p.id] = nil
        order.removeAll { $0 == p.id }
    }

    // MARK: moving

    /// What a person is doing now (engine.ts poseOf).
    public func pose(of p: Person) -> Office3D.Pose {
        if !p.arrived { return .walk }
        if p.id == OfficeCrowd.atlasID { return .host }
        guard let a = p.actor, let s = p.spot else { return .stand }
        if s.key.hasPrefix("desk") {
            if a.state == .quiet { return .doze }
            if a.state == .working || a.state == .helping { return .type }
            return .sit
        }
        if s.room == "boardroom" && a.state == .waiting { return s.pose == .sit ? .wait : .stand }
        return s.pose
    }

    /// The angle `from` turned towards `to` by the share k (engine.ts turn).
    static func turn(_ from: Double, _ to: Double, _ k: Double) -> Double {
        var d = to - from
        while d > Double.pi { d -= Double.pi * 2 }
        while d < -Double.pi { d += Double.pi * 2 }
        return from + d * min(1, k)
    }

    /// Moves everyone `dt` seconds along their path, turns Atlas to whoever waits in the boardroom, updates the monitors.
    public func step(dt: Double, still: Bool) {
        var waiting: Person?
        for id in order {
            guard let p = people[id], !p.gone else { continue }
            if let next = p.path.first {
                let dx = next.x - p.x, dz = next.z - p.z
                let d = (dx * dx + dz * dz).squareRoot()
                let stepLen = OfficeCrowd.walkSpeed * dt
                if d <= stepLen {
                    p.x = next.x; p.z = next.z
                    p.path.removeFirst()
                    if p.path.isEmpty { arrive(p) }
                } else {
                    p.x += dx / d * stepLen
                    p.z += dz / d * stepLen
                    p.rot = OfficeCrowd.turn(p.rot, atan2(dx, dz), dt * 10)
                }
            }
            if waiting == nil, p.actor?.state == .waiting, p.arrived, p.spot?.room == "boardroom" { waiting = p }
        }
        let a = atlas
        let face = waiting.map { atan2($0.x - a.x, $0.z - a.z) } ?? (Office3D.atlasSpot.face + Double.pi)
        a.rot = still ? face : OfficeCrowd.turn(a.rot, face, dt * 3)
        refreshScreens()
    }

    private func refreshScreens() {
        var atDesk: [Int: Person] = [:]
        for id in order {
            if let p = people[id], p.actor != nil, p.arrived, p.spot?.key.hasPrefix("desk") == true, let i = deskOf[id] {
                atDesk[i] = p
            }
        }
        let assigned = Set(deskOf.values)
        for i in 0..<Office3D.desks.count {
            var scr = OfficeScreen.off
            let a = atDesk[i]?.actor
            if let a { scr = a.state == .quiet ? .off : a.screen } else if assigned.contains(i) { scr = .idle }
            screens[i] = scr
            lit[i] = a != nil && scr != .off && scr != .idle
        }
    }
}
