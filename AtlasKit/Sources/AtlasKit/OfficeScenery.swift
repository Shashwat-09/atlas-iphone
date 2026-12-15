import Foundation

/// What stands outside the 3D Office and the warm lights of its night look: the trees, bushes, lamp posts and the
/// pools of light on the floor. Ported from apps/island/src/office/three/build.ts. Plain numbers.
public enum OfficeScenery {
    /// build.ts rng(seed): a small linear congruential generator.
    struct Rng {
        var s: UInt32
        init(_ seed: UInt32) { s = seed }
        mutating func next() -> Double {
            s = s &* 1664525 &+ 1013904223
            return Double(s) / 4294967296
        }
    }

    public struct Tree: Equatable {
        public let x: Double, z: Double, scale: Double
        /// A turn for each of the three cones.
        public let turns: [Double]
    }

    /// 150 trees in a ring round the building (kept off the path and the sign), then nine placed by hand.
    public static let trees: [Tree] = {
        var r = Rng(77)
        var out: [Tree] = []
        for _ in 0..<150 {
            let ang = r.next() * Double.pi * 2
            let rad = 27 + r.next() * 34
            let x = cos(ang) * rad * 1.05, z = sin(ang) * rad * 0.82
            if abs(z + 0.5) < 3.5 && x > 18 && x < 34 { continue }
            if x > 30 && x < 35 && z > -16 && z < 22 { continue }
            let sc = 0.8 + r.next() * 0.9
            out.append(Tree(x: x, z: z, scale: sc, turns: [r.next() * 3, r.next() * 3, r.next() * 3]))
        }
        let placed: [(Double, Double, Double)] = [
            (21, 9.5, 1), (22.5, -8, 1.2), (-21, 4, 1.1), (-22, -6, 1.3), (-6, 15.5, 0.9),
            (8, 15.8, 1), (20.5, 13.5, 0.8), (-14, -15.5, 1.2), (4, -15.8, 1.1),
        ]
        for (x, z, sc) in placed { out.append(Tree(x: x, z: z, scale: sc, turns: [0, 0, 0])) }
        return out
    }()

    /// Bushes along the front and the right side of the building.
    public static let bushes: [(x: Double, z: Double)] = {
        var out: [(x: Double, z: Double)] = []
        var x = -16.0
        while x <= 16 { out.append((x: x, z: 12.9)); x += 2.6 }
        var z = -10.0
        while z <= 10 { if abs(z + 0.5) > 2.5 { out.append((x: 18.9, z: z)) }; z += 2.8 }
        return out
    }()

    public static let lampPosts: [(x: Double, z: Double)] = [(21, 1.4), (25.5, -2.4), (30, 1.4), (32.4, 8), (32.4, -6)]

    /// A pool of warm light on the floor at night.
    public struct Pool: Equatable {
        public let x: Double, z: Double, size: Double
        public let hex: String
        public let opacity: Double
    }

    /// Under each lamp post, then under each room's lamps, then along the hall.
    public static let nightPools: [Pool] = {
        var out: [Pool] = []
        for p in lampPosts { out.append(Pool(x: p.x, z: p.z, size: 5, hex: "#ffcf8a", opacity: 0.5)) }
        let rooms: [(Double, Double, Double)] = [
            (3.2, -7.2, 5.5), (12.5, -7.2, 5.5), (-6, -7, 4.5), (-14.5, -7, 4),
            (-13.5, 6.5, 4.5), (-3.5, 7, 5), (7, 6.5, 4.2), (15, 3.6, 3),
        ]
        for (x, z, rad) in rooms { out.append(Pool(x: x, z: z, size: rad * 2.1, hex: "#ffb86b", opacity: 0.33)) }
        for x in [-12.0, 0, 12] { out.append(Pool(x: x, z: -0.5, size: 4, hex: "#ffcf9a", opacity: 0.25)) }
        return out
    }()
}
