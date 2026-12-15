import Foundation

/// The places people go in the 3D Office and the grid they walk on. Ported from apps/island/src/office/three/plan.ts
/// (spots, grid, A*). Metres; x to the right, z towards the viewer. Nothing here knows about SceneKit.
extension Office3D {
    /// Where a person stands, sits or works. `face` is the angle they look along (0 = towards -z, the back wall).
    public struct Spot: Equatable {
        public let key: String
        public let room: String
        public let x: Double, z: Double
        public let face: Double
        public let pose: Pose
        public let seat: Double
    }

    static let faceBack = 0.0
    static let faceFront = Double.pi
    static let faceLeft = Double.pi / 2
    static let faceRight = -Double.pi / 2

    private static func spot(_ key: String, _ room: String, _ x: Double, _ z: Double, _ face: Double, _ pose: Pose,
                             seat: Double = 0.5) -> Spot {
        Spot(key: key, room: room, x: x, z: z, face: face, pose: pose, seat: seat)
    }

    /// The desks as spots, in the same order as `desks`.
    public static let deskSpots: [Spot] = desks.map {
        Spot(key: $0.key, room: $0.room, x: $0.x, z: $0.z, face: $0.face, pose: .type, seat: $0.seat)
    }

    public static let boardSeats: [Spot] = {
        var out: [Spot] = []
        for i in 0..<4 {
            let z = -8.9 + Double(i) * 1.3
            out.append(spot("board-l\(i)", "boardroom", -7.45, z, faceRight, .sit))
            out.append(spot("board-r\(i)", "boardroom", -4.55, z, faceLeft, .sit))
        }
        out.append(spot("board-end", "boardroom", -6, -3.7, faceBack, .sit))
        return out
    }()

    /// Atlas stands by the boardroom screen.
    public static let atlasSpot = spot("atlas", "boardroom", -7.9, -10.7, faceFront - 0.5, .host)

    public static let loungeSpots: [Spot] = [
        spot("sofa-a0", "lounge", -6.0, 10.5, faceBack, .sit, seat: 0.45),
        spot("sofa-a1", "lounge", -4.9, 10.5, faceBack, .sit, seat: 0.45),
        spot("sofa-a2", "lounge", -3.8, 10.5, faceBack, .sit, seat: 0.45),
        spot("sofa-b0", "lounge", -8.1, 6.2, faceRight, .sit, seat: 0.45),
        spot("sofa-b1", "lounge", -8.1, 7.4, faceRight, .sit, seat: 0.45),
        spot("arm-0", "lounge", -1.65, 9.8, faceBack - 0.6, .sit, seat: 0.45),
        spot("bean-0", "lounge", 0.6, 6.4, faceLeft, .sit, seat: 0.3),
        spot("bean-1", "lounge", 1.2, 8.4, faceLeft + 0.4, .sit, seat: 0.3),
    ]

    public static let kitchenSpots: [Spot] = [
        spot("coffee-0", "kitchen", -16.4, 3.4, faceLeft, .coffee),
        spot("coffee-1", "kitchen", -16.4, 4.6, faceLeft, .coffee),
        spot("stool-0", "kitchen", -13.9, 6.1, faceLeft, .sit, seat: 0.7),
        spot("stool-1", "kitchen", -13.9, 7.3, faceLeft, .sit, seat: 0.7),
        spot("table-0", "kitchen", -13.9, 10.3, faceRight, .sit, seat: 0.48),
        spot("table-1", "kitchen", -11.1, 10.3, faceLeft, .sit, seat: 0.48),
        spot("table-2", "kitchen", -12.5, 9.0, faceFront, .sit, seat: 0.48),
    ]

    public static let gameSpots: [Spot] = [
        spot("pool-0", "games", 5.0, 6.0, faceRight, .play),
        spot("pool-1", "games", 9.1, 7.0, faceLeft, .play),
        spot("pool-2", "games", 7.0, 4.1, faceFront, .stand),
        spot("arcade-0", "games", 9.95, 3.0, faceRight, .play),
        spot("arcade-1", "games", 9.95, 4.2, faceRight, .play),
        spot("foos-0", "games", 5.0, 9.5, faceFront, .play),
        spot("foos-1", "games", 5.0, 10.9, faceBack, .play),
        spot("games-sofa", "games", 9.6, 11.35, faceBack, .sit, seat: 0.45),
    ]

    /// Where somebody with no desk free waits, in the workspace (engine.ts STAND_SPOTS).
    public static let standSpots: [Spot] = (0..<6).map { i in
        spot("stand-\(i)", "workspace", 16.6 - Double(i % 2) * 0.9, -9.6 + Double(i / 2) * 1.2, faceRight + Double.pi, .stand)
    }

    /// Just outside the front door: where people go when they leave, and come in from.
    public static let doorOut = (x: 21.5, z: -0.5)

    // MARK: furniture that blocks the way

    /// build.ts's blk(): a box (centre, size, padding) people walk around.
    struct Block { let x: Double, z: Double, w: Double, d: Double, pad: Double }

    static let plantSpots: [(Double, Double)] = [
        (-0.4, -11.4), (17.4, -2.6), (6.4, -11.5), (9.6, -11.5),            // workspace
        (-10.4, -11.4), (-1.6, -11.4), (-10.4, -2.6),                        // boardroom
        (-11.6, -2.6), (-17.4, -2.6),                                        // developer office
        (-17.3, -0.5), (9.0, -1.6),                                          // hall
        (-9.6, 11.4), (-9.6, 1.6),                                           // kitchen
        (2.3, 11.3), (3.6, 1.6),                                             // lounge, games
        (17.4, 6.0),                                                         // private office
    ]

    static let blocks: [Block] = {
        var b: [Block] = []
        func blk(_ x: Double, _ z: Double, _ w: Double, _ d: Double, _ pad: Double = 0.15) {
            b.append(Block(x: x, z: z, w: w, d: d, pad: pad))
        }
        for d in desks {
            let c = abs(cos(d.deskRot)), s = abs(sin(d.deskRot))
            blk(d.deskX, d.deskZ, c * 1.5 + s * 0.8, s * 1.5 + c * 0.8, 0.1)
        }
        for (x, z) in plantSpots { blk(x, z, 0.5, 0.5) }
        blk(17.3, -11.2, 0.7, 0.6)                          // printer
        blk(boardTable.x, boardTable.z, boardTable.w, boardTable.d, 0.05)
        blk(-6, -11.55, 2.6, 0.45)                          // under the screen
        blk(-14.5, -11.75, 3.6, 0.4)                        // shelf, developer office
        blk(-12, -10.6, 1, 0.9)
        blk(-3.8, 0.55, 2.2, 0.5, 0.05)                     // hall bench
        blk(-17.5, 6.6, 0.72, 8.6, 0.1)                     // kitchen counter
        blk(-17.5, 1.6, 0.8, 0.75)                          // fridge
        blk(-14.7, 6.7, 0.9, 2.6, 0.08)                     // island
        blk(-12.5, 10.3, 2.0, 1.0, 0.05)                    // dining table
        blk(-4.9, 10.7, 3.6, 0.9)                           // sofas
        blk(-8.3, 6.8, 0.9, 2.6)
        blk(-1.6, 9.9, 1.0, 1.0)
        blk(-4.7, 7.3, 1.6, 0.9)                            // coffee table
        blk(-4.8, 3.0, 3.0, 0.5)                            // media console
        blk(2.7, 4.4, 0.4, 2.4)                             // shelf, lounge
        blk(7, 6.5, 1.5, 2.7, 0.2)                          // pool table
        blk(10.65, 3.0, 0.75, 0.8)                          // arcades
        blk(10.65, 4.2, 0.75, 0.8)
        blk(5.0, 10.2, 1.3, 0.7)                            // foosball
        blk(9.6, 11.4, 2.2, 0.85)                           // games sofa
        blk(15.6, 1.25, 2.4, 0.4)                           // shelf, private office (moved 1.1 m right to clear the doorway)
        blk(12.4, 5.6, 1.8, 0.8)
        blk(12.6, 7.1, 2.6, 0.6)                            // sink counter
        return b
    }()

    /// The walking grid with walls (doorways open), furniture and the restrooms blocked.
    public static func makeGrid() -> Grid {
        let g = Grid()
        for w in walls { g.wall(w) }
        for k in blocks {
            g.block(k.x - k.w / 2 - k.pad, k.z - k.d / 2 - k.pad, k.x + k.w / 2 + k.pad, k.z + k.d / 2 + k.pad)
        }
        g.block(14.5, 6.5, 18, 12)
        return g
    }

    // MARK: walking grid

    public final class Grid {
        static let cellSize = 0.4
        static let gx0 = -19.0, gx1 = 24.0, gz0 = -13.0, gz1 = 13.0
        static let gw = Int(((gx1 - gx0) / cellSize).rounded(.up))
        static let gh = Int(((gz1 - gz0) / cellSize).rounded(.up))
        private var blocked: [Bool]

        public init() { blocked = Array(repeating: false, count: Grid.gw * Grid.gh) }

        func cell(_ x: Double, _ z: Double) -> (Int, Int) {
            (Int(((x - Grid.gx0) / Grid.cellSize).rounded(.down)), Int(((z - Grid.gz0) / Grid.cellSize).rounded(.down)))
        }
        private func inside(_ i: Int, _ j: Int) -> Bool { i >= 0 && j >= 0 && i < Grid.gw && j < Grid.gh }
        func free(_ i: Int, _ j: Int) -> Bool { inside(i, j) && !blocked[j * Grid.gw + i] }
        func isFree(x: Double, z: Double) -> Bool { let c = cell(x, z); return free(c.0, c.1) }
        private func centre(_ i: Int, _ j: Int) -> (Double, Double) {
            (Grid.gx0 + (Double(i) + 0.5) * Grid.cellSize, Grid.gz0 + (Double(j) + 0.5) * Grid.cellSize)
        }

        public func block(_ x0: Double, _ z0: Double, _ x1: Double, _ z1: Double) {
            let a = cell(min(x0, x1), min(z0, z1)), b = cell(max(x0, x1), max(z0, z1))
            guard a.0 <= b.0, a.1 <= b.1 else { return }
            for j in a.1...b.1 { for i in a.0...b.0 where inside(i, j) { blocked[j * Grid.gw + i] = true } }
        }

        /// Walls, with their doorways left open.
        public func wall(_ w: Wall) {
            let len = w.length
            guard len > 0 else { return }
            var d = 0.0
            while d <= len {
                defer { d += Grid.cellSize / 2 }
                if w.gaps.contains(where: { d > $0.0 + 0.15 && d < $0.1 - 0.15 }) { continue }
                let x = w.ax + (w.bx - w.ax) * d / len, z = w.az + (w.bz - w.az) * d / len
                block(x - 0.2, z - 0.2, x + 0.2, z + 0.2)
            }
        }

        private func nearestFree(_ i: Int, _ j: Int) -> (Int, Int) {
            if free(i, j) { return (i, j) }
            for r in 1..<8 {
                for dj in -r...r { for di in -r...r where max(abs(di), abs(dj)) == r && free(i + di, j + dj) {
                    return (i + di, j + dj)
                } }
            }
            return (i, j)
        }

        private func clear(_ ax: Double, _ az: Double, _ bx: Double, _ bz: Double) -> Bool {
            let n = Int((((bx - ax) * (bx - ax) + (bz - az) * (bz - az)).squareRoot() / (Grid.cellSize / 3)).rounded(.up))
            guard n > 1 else { return true }
            for k in 1..<n {
                let f = Double(k) / Double(n)
                let c = cell(ax + (bx - ax) * f, az + (bz - az) * f)
                if !free(c.0, c.1) { return false }
            }
            return true
        }

        /// A short walkable path from a to b (A* on the grid, then straightened), ending exactly at b.
        public func path(from a: (x: Double, z: Double), to b: (x: Double, z: Double)) -> [(x: Double, z: Double)] {
            let s = nearestFree(cell(a.x, a.z).0, cell(a.x, a.z).1)
            let t = nearestFree(cell(b.x, b.z).0, cell(b.x, b.z).1)
            let gw = Grid.gw
            let si = s.1 * gw + s.0, ti = t.1 * gw + t.0
            guard inside(s.0, s.1), inside(t.0, t.1) else { return [b] }
            var g = [Double](repeating: .infinity, count: gw * Grid.gh)
            var from = [Int](repeating: -1, count: gw * Grid.gh)
            var heap = Heap()
            g[si] = 0
            heap.push(si, 0)
            func h(_ k: Int) -> Double {
                let dx = Double(k % gw - t.0), dz = Double(k / gw - t.1)
                return (dx * dx + dz * dz).squareRoot()
            }
            var found = false
            while let k = heap.pop() {
                if k == ti { found = true; break }
                let i = k % gw, j = k / gw
                for dj in -1...1 { for di in -1...1 {
                    if di == 0 && dj == 0 { continue }
                    let ni = i + di, nj = j + dj
                    if !free(ni, nj) { continue }
                    if di != 0 && dj != 0 && (!free(i + di, j) || !free(i, j + dj)) { continue }
                    let nk = nj * gw + ni
                    let cost = g[k] + (di != 0 && dj != 0 ? 2.0.squareRoot() : 1)
                    if cost < g[nk] {
                        g[nk] = cost
                        from[nk] = k
                        heap.push(nk, cost + h(nk))
                    }
                } }
            }
            if !found { return [b] }
            var cells: [(Double, Double)] = []
            var k = ti
            while k != -1 { cells.append(centre(k % gw, k / gw)); k = from[k] }
            cells.reverse()
            cells[0] = (a.x, a.z)
            var out: [(x: Double, z: Double)] = []
            var anchor = cells[0]
            if cells.count > 1 {
                for k in 1..<cells.count where !clear(anchor.0, anchor.1, cells[k].0, cells[k].1) {
                    anchor = cells[k - 1]
                    out.append((x: anchor.0, z: anchor.1))
                }
            }
            out.append(b)
            return out
        }
    }

    /// A binary min-heap of (key, priority).
    struct Heap {
        private var keys: [Int] = []
        private var pri: [Double] = []

        mutating func push(_ key: Int, _ p: Double) {
            keys.append(key); pri.append(p)
            var i = keys.count - 1
            while i > 0 {
                let up = (i - 1) / 2
                if pri[up] <= pri[i] { break }
                keys.swapAt(up, i); pri.swapAt(up, i)
                i = up
            }
        }

        mutating func pop() -> Int? {
            guard let top = keys.first else { return nil }
            let lk = keys.removeLast(), lp = pri.removeLast()
            if !keys.isEmpty {
                keys[0] = lk; pri[0] = lp
                var i = 0
                while true {
                    let l = 2 * i + 1, r = l + 1
                    var m = i
                    if l < keys.count && pri[l] < pri[m] { m = l }
                    if r < keys.count && pri[r] < pri[m] { m = r }
                    if m == i { break }
                    keys.swapAt(m, i); pri.swapAt(m, i)
                    i = m
                }
            }
            return top
        }
    }
}
