import Foundation

/// A point in the 3D brain (the same units as the laptop's three.js scene, the middle at 0,0,0).
/// x runs back to front, y bottom to top, z from one side to the other.
public struct BrainV3: Equatable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
}

public struct BrainRGB: Equatable {
    public var r: Float
    public var g: Float
    public var b: Float
}

/// A faint backdrop made of many small points (the brain's neurons, the galaxy's dust), each with a colour.
public struct BrainCloud: Equatable {
    public var points: [BrainV3]
    public var colours: [BrainRGB]
}

/// Where the camera starts for each look, and how it moves. phi: down from straight above; theta: around;
/// spin: radians a second when it turns by itself.
public struct BrainCamera: Equatable {
    public var phi: Double
    public var theta: Double
    public var dist: Double
    public var spin: Double
}

/// The 3D Brain's maths without any drawing: a port of the laptop's brain/layout.ts (same shapes, same seeds), so the
/// phone's brain and the laptop's look alike. Pure functions; SceneKit lives in the app.
public enum BrainLayout3D {
    /// Kinds with their own region or arm, in the laptop's order (everything but "you").
    public static let kinds = ["person", "place", "project", "app", "music", "habit", "pref", "reminder", "research", "chat"]

    public static let regions: [String: BrainV3] = [
        "research": BrainV3(1.0, 0.62, 0.5), "pref": BrainV3(0.95, 0.55, -0.55), "project": BrainV3(0.28, 0.95, 0.42),
        "reminder": BrainV3(0.3, 0.92, -0.45), "app": BrainV3(-0.55, 0.75, 0.55), "music": BrainV3(0.25, -0.38, 0.85),
        "person": BrainV3(0.2, -0.36, -0.85), "place": BrainV3(-0.95, 0.3, -0.62), "habit": BrainV3(-1.08, -0.62, 0.32),
        "chat": BrainV3(-0.85, 0.28, 0.72),
    ]
    public static let youLiving = BrainV3(0.05, 0.05, 0)
    public static let galaxyRadius = 3.2
    static let twist = 2.1
    static let golden = 2.39996323

    public static func camera(for look: BrainMapLook) -> BrainCamera {
        switch look {
        case .brain: return BrainCamera(phi: 1.12, theta: 0.95, dist: 3.75, spin: 2 * Double.pi / 110)
        case .galaxy: return BrainCamera(phi: 0.98, theta: 0.5, dist: 9.6, spin: 2 * Double.pi / 140)
        }
    }

    /// The camera stays between about half and twice its starting distance.
    public static func clampDist(_ d: Double, look: BrainMapLook) -> Double {
        let base = camera(for: look).dist
        if !d.isFinite { return base }
        return min(base * 1.9, max(base * 0.45, d))
    }

    /// Looking down from straight above or straight below would flip the view, so phi stays between these.
    public static func clampPhi(_ p: Double) -> Double {
        if !p.isFinite { return 1 }
        return min(Double.pi - 0.25, max(0.25, p))
    }

    /// A memory's ball size in scene units: bigger when used more, and "you" biggest.
    public static func nodeSize(kind: String, weight: Double) -> Double {
        let w = weight.isFinite ? weight : 1
        let px = kind == "you" ? 10 : 3.5 + 2 * min(9, max(1, w)).squareRoot()
        return px * 0.009
    }

    /// "#rrggbb" as 0...1 numbers (grey when it can't be read).
    public static func rgb(_ hex: String) -> BrainRGB {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0xc7c7cc
        return BrainRGB(r: Float((v >> 16) & 255) / 255, g: Float((v >> 8) & 255) / 255, b: Float(v & 255) / 255)
    }

    // MARK: Random numbers

    /// A seeded random number between 0 and 1, so the same brain lays out the same way each time it opens.
    public static func seeded(_ seed: Int) -> () -> Double {
        var s = seed % 2_147_483_647
        if s == 0 { s = 11 }
        return {
            s = (s * 16807) % 2_147_483_647
            return Double(s) / 2_147_483_647
        }
    }

    /// FNV-1a over the id's UTF-16 units, as the laptop does.
    public static func hash(_ id: String) -> UInt32 {
        var h: UInt32 = 2_166_136_261
        for u in id.utf16 { h = (h ^ UInt32(u)) &* 16_777_619 }
        return h
    }

    // MARK: The living brain

    /// Is p inside the brain's shape: two hemispheres, the temporal lobes under them, the cerebellum at the back.
    public static func insideBrain(_ p: BrainV3) -> Bool {
        let x = p.x, y = p.y, z = p.z
        func e(_ cx: Double, _ cy: Double, _ cz: Double, _ rx: Double, _ ry: Double, _ rz: Double) -> Bool {
            let a = (x - cx) / rx, b = (y - cy) / ry, c = (z - cz) / rz
            return a * a + b * b + c * c <= 1
        }
        if abs(z) < 0.08 && y > 0.3 { return false }
        let az = abs(z)
        let xn = max(-1, min(1, x / 1.55))
        let cerebrum = e(0, 0.18, 0, 1.55, 1.02 * (1 - 0.13 * xn), 1.22 * (1 - 0.1 * xn)) && y > -0.55
        let temporal = e(0.2, -0.42, 0, 0.82, 0.42, 1.18) && az > 0.32
        let cerebellum = e(-1.15, -0.72, 0, 0.6, 0.36, 0.85)
        let stem = ((x + 0.42) * (x + 0.42) + z * z).squareRoot() < 0.2 && y < -0.3 && y > -1.3
        return cerebrum || temporal || cerebellum || stem
    }

    /// How far in from the surface p is (0 on the surface), found by stepping outwards from the middle.
    static func surfaceDepth(_ p: BrainV3) -> Double {
        let len = (p.x * p.x + (p.y - 0.1) * (p.y - 0.1) + p.z * p.z).squareRoot()
        let l = len == 0 ? 1 : len
        let dx = p.x / l, dy = (p.y - 0.1) / l, dz = p.z / l
        var s = 0.02
        while s < 0.6 {
            if !insideBrain(BrainV3(p.x + dx * s, p.y + dy * s, p.z + dz * s)) { return s }
            s += 0.02
        }
        return 0.6
    }

    /// The faint neurons the brain is made of: up to `count` points inside the shape, most near its surface, each
    /// tinted by the nearest region's colour and brighter on the ridges of the folds.
    public static func brainTissue(count: Int, seed: Int = 7) -> BrainCloud {
        let r = seeded(seed)
        var points: [BrainV3] = []
        var colours: [BrainRGB] = []
        let base = mix(rgb("#7d8cff"), rgb("#ffffff"), 0.35)
        let regionCols = kinds.compactMap { k in regions[k].map { ($0, rgb(BrainMap.kindColours[k] ?? "#c7c7cc")) } }
        var guardN = 0
        while points.count < count && guardN < count * 120 {
            guardN += 1
            let p = BrainV3((r() * 2 - 1) * 1.6, -1.25 + r() * 2.35, (r() * 2 - 1) * 1.3)
            if !insideBrain(p) { continue }
            let depth = surfaceDepth(p)
            if r() > exp(-depth * 24) + 0.025 { continue }
            let fold = 0.035 * sin(p.x * 9 + sin(p.z * 7) * 2) * cos(p.y * 8)
            let k = 1 + fold
            let q = BrainV3(p.x * k, p.y * k, p.z * k)
            let i = points.count
            var best = Double.infinity
            var col = base
            for (c, rc) in regionCols {
                let d = ((q.x - c.x) * (q.x - c.x) + (q.y - c.y) * (q.y - c.y) + (q.z - c.z) * (q.z - c.z)).squareRoot()
                if d < best { best = d; col = rc }
            }
            let tint = mix(base, col, Float(max(0, 0.75 - best * 0.9)))
            let g = sin(q.x * 7.5 + sin(q.z * 6) * 1.8 + q.y * 3) * cos(q.y * 6.5 - q.z * 2.2)
            let b = Float((0.5 + Double((i * 7919) % 100) / 100 * 0.35) * (0.28 + 1.1 * max(0, g)))
            points.append(q)
            colours.append(BrainRGB(r: min(1, tint.r * b), g: min(1, tint.g * b), b: min(1, tint.b * b)))
        }
        return BrainCloud(points: points, colours: colours)
    }

    static func mix(_ a: BrainRGB, _ b: BrainRGB, _ t: Float) -> BrainRGB {
        return BrainRGB(r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t)
    }

    /// Each memory in its kind's region: a small ball of cells around the region's centre, the busiest in the middle.
    public static func livingLayout(_ nodes: [BrainMapNode]) -> [String: BrainV3] {
        var out: [String: BrainV3] = [:]
        var byKind: [String: [BrainMapNode]] = [:]
        for n in nodes {
            if n.kind == "you" { out[n.id] = youLiving; continue }
            byKind[n.kind, default: []].append(n)
        }
        for (kind, unsorted) in byKind {
            guard let c = regions[kind] else { continue }
            let list = unsorted.sorted { $0.weight != $1.weight ? $0.weight > $1.weight : $0.id < $1.id }
            let count = Double(list.count)
            let spread = min(0.42, 0.1 + 0.045 * count.squareRoot())
            for (i, n) in list.enumerated() {
                let t = list.count == 1 ? 0 : Double(i) / (count - 1)
                let y = 1 - 2 * ((Double(i) + 0.5) / count)
                let ring = max(0, 1 - y * y).squareRoot()
                let a = Double(i) * golden + Double(hash(n.id) % 100) / 100
                let rr = list.count == 1 ? 0 : spread * cbrt(0.15 + 0.85 * t)
                out[n.id] = BrainV3(c.x + cos(a) * ring * rr, c.y + y * rr * 0.8, c.z + sin(a) * ring * rr)
            }
        }
        return out
    }

    // MARK: The galaxy

    public static func armAngle(_ ki: Int) -> Double { return Double(ki) * 2 * Double.pi / Double(kinds.count) }

    /// A point on arm `ki` at distance r from the core, before any jitter.
    public static func onArm(_ ki: Int, _ r: Double) -> BrainV3 {
        let a = armAngle(ki) + twist * log(1 + r)
        return BrainV3(cos(a) * r, 0, sin(a) * r)
    }

    /// Each memory a star on its kind's arm: the newest nearest the core, the oldest at the rim.
    public static func galaxyLayout(_ nodes: [BrainMapNode]) -> [String: BrainV3] {
        var out: [String: BrainV3] = [:]
        for (ki, k) in kinds.enumerated() {
            let list = nodes.filter { $0.kind == k }.sorted {
                let a = $0.learnedAt ?? 0, b = $1.learnedAt ?? 0
                return a != b ? a > b : $0.id < $1.id
            }
            for (i, n) in list.enumerated() {
                let t = list.count == 1 ? 0.3 : Double(i) / Double(list.count - 1)
                let rnd = seeded(Int(hash(n.id)))
                let r = 0.55 + (galaxyRadius - 0.75) * pow(t, 0.85) + (rnd() - 0.5) * 0.12
                let p = onArm(ki, r)
                let off = (rnd() - 0.5) * (0.22 + r * 0.16)
                let a = atan2(p.z, p.x) + Double.pi / 2
                out[n.id] = BrainV3(p.x + cos(a) * off, (rnd() - 0.5) * 0.08 * (1.2 - r / galaxyRadius), p.z + sin(a) * off)
            }
        }
        for n in nodes where n.kind == "you" { out[n.id] = BrainV3(0, 0, 0) }
        return out
    }

    /// Dust along the arms and a warm bulge round the core, in each arm's colour.
    public static func galaxyDust(count: Int, seed: Int = 11) -> BrainCloud {
        let r = seeded(seed)
        var points: [BrainV3] = []
        var colours: [BrainRGB] = []
        let bulge = rgb("#ffe7c4")
        let armCols = kinds.map { mix(rgb(BrainMap.kindColours[$0] ?? "#c7c7cc"), rgb("#ffffff"), 0.25) }
        for i in 0..<max(0, count) {
            let jitter = 0.6 + Float((i * 7919) % 100) / 250
            if r() < 0.22 {
                let rad = pow(r(), 2.2) * 0.75, a = r() * Double.pi * 2
                points.append(BrainV3(cos(a) * rad, (r() - 0.5) * 0.22 * (1 - rad), sin(a) * rad))
                let b = 0.8 * Float(1.15 - min(1, rad / 3.6) * 0.6) * jitter
                colours.append(BrainRGB(r: min(1, bulge.r * b), g: min(1, bulge.g * b), b: min(1, bulge.b * b)))
                continue
            }
            let ki = min(kinds.count - 1, Int(r() * Double(kinds.count)))
            let rad = 0.35 + pow(r(), 0.8) * (galaxyRadius + 0.2)
            let p = onArm(ki, rad)
            let spread = 0.08 + rad * 0.09
            points.append(BrainV3(p.x + (r() - 0.5) * spread * 2, (r() - 0.5) * 0.1, p.z + (r() - 0.5) * spread * 2))
            let c = armCols[ki]
            let b = 0.9 * Float(1.15 - min(1, rad / 3.6) * 0.6) * jitter
            colours.append(BrainRGB(r: min(1, c.r * b), g: min(1, c.g * b), b: min(1, c.b * b)))
        }
        return BrainCloud(points: points, colours: colours)
    }

    // MARK: Both

    public static func layout(_ graph: BrainMapGraph, look: BrainMapLook) -> [String: BrainV3] {
        return look == .brain ? livingLayout(graph.nodes) : galaxyLayout(graph.nodes)
    }
}
