import Foundation

/// The 3D Office as plain numbers: the floor plan, the desks, how people look and move, the camera and tap
/// picking. Ported from apps/island/src/office/three (plan.ts, look.ts, people.ts, pace.ts). Metres; x to
/// the right, z towards the viewer, y up. Nothing here knows about SceneKit.
public enum Office3D {
    // MARK: floor plan

    public struct Room: Equatable {
        public let id: String
        public let x0: Double, x1: Double, z0: Double, z1: Double
        public let floor: String
    }

    public static let rooms: [Room] = [
        Room(id: "devoffice", x0: -18, x1: -11, z0: -12, z1: -2, floor: "wood"),
        Room(id: "boardroom", x0: -11, x1: -1, z0: -12, z1: -2, floor: "board"),
        Room(id: "workspace", x0: -1, x1: 18, z0: -12, z1: -2, floor: "carpet"),
        Room(id: "hall", x0: -18, x1: 18, z0: -2, z1: 1, floor: "hall"),
        Room(id: "kitchen", x0: -18, x1: -9, z0: 1, z1: 12, floor: "tile"),
        Room(id: "lounge", x0: -9, x1: 3, z0: 1, z1: 12, floor: "wood"),
        Room(id: "games", x0: 3, x1: 11, z0: 1, z1: 12, floor: "woodDark"),
        Room(id: "office2", x0: 11, x1: 18, z0: 1, z1: 6.5, floor: "wood"),
        Room(id: "bath", x0: 11, x1: 18, z0: 6.5, z1: 12, floor: "tile"),
    ]

    /// Flat floor colours (no texture files).
    public static func floorHex(_ kind: String) -> String {
        switch kind {
        case "carpet": return "#6f7f94"
        case "board": return "#5b4a3c"
        case "wood": return "#b88a5e"
        case "woodDark": return "#7a5538"
        case "tile": return "#d9d6cf"
        default: return "#bdb5a6"
        }
    }

    public static let wallHeight = 2.3
    /// The two walls that face the viewer are cut low, like a dollhouse.
    public static let lowHeight = 0.9
    /// Outer walls are thicker, as build.ts addWall.
    public static func thickness(of w: Wall) -> Double { w.outer ? 0.3 : 0.14 }

    public struct Wall: Equatable {
        public let ax: Double, az: Double, bx: Double, bz: Double
        public let gaps: [(Double, Double)]
        public let h: Double
        public let glass: Bool
        public let outer: Bool

        /// The wall's direction as build.ts: atan2(dz, dx).
        public var angle: Double { atan2(bz - az, bx - ax) }
        public var length: Double { ((bx - ax) * (bx - ax) + (bz - az) * (bz - az)).squareRoot() }

        public static func == (l: Wall, r: Wall) -> Bool {
            l.ax == r.ax && l.az == r.az && l.bx == r.bx && l.bz == r.bz && l.h == r.h
                && l.glass == r.glass && l.outer == r.outer && l.gaps.elementsEqual(r.gaps, by: { $0 == $1 })
        }
    }

    private static func wall(_ a: (Double, Double), _ b: (Double, Double), gaps: [(Double, Double)] = [], h: Double? = nil,
                             glass: Bool = false, outer: Bool = false) -> Wall {
        Wall(ax: a.0, az: a.1, bx: b.0, bz: b.1, gaps: gaps, h: h ?? wallHeight, glass: glass, outer: outer)
    }

    public static let walls: [Wall] = [
        wall((-18, -12), (18, -12), outer: true),
        wall((-18, -12), (-18, 12), outer: true),
        wall((18, -12), (18, 12), gaps: [(10.2, 12.8)], h: lowHeight, outer: true),
        wall((-18, 12), (18, 12), h: lowHeight, outer: true),
        wall((-18, -2), (-11, -2), gaps: [(3.6, 5.0)]),
        wall((-11, -2), (-1, -2), gaps: [(4.2, 5.8)], glass: true),
        wall((-1, -2), (18, -2), gaps: [(1.6, 3.6), (12.6, 14.6)], glass: true),
        wall((-11, -12), (-11, -2)),
        wall((-1, -12), (-1, -2)),
        wall((-18, 1), (-9, 1), gaps: [(2.2, 6.8)]),
        wall((-9, 1), (3, 1), gaps: [(2.0, 8.6)]),
        wall((3, 1), (11, 1), gaps: [(2.6, 4.2)]),
        wall((11, 1), (18, 1), gaps: [(1.8, 3.2)]),
        wall((-9, 1), (-9, 12), gaps: [(4.0, 7.0)]),
        wall((3, 1), (3, 12), gaps: [(3.0, 4.6)]),
        wall((11, 1), (11, 12), gaps: [(7.6, 8.9)]),
        wall((11, 6.5), (18, 6.5)),
        wall((14.5, 6.5), (14.5, 12), h: 1.9),
    ]

    /// One solid stretch of wall between its doorways.
    public struct WallPiece: Equatable {
        public let cx: Double, cz: Double
        public let length: Double
        /// True when the piece runs along x (else along z).
        public let alongX: Bool
        public let h: Double
        public let glass: Bool
        /// Distances along the wall from a where this stretch starts and ends.
        public let from: Double, to: Double
    }

    public static func pieces(of w: Wall) -> [WallPiece] {
        let dx = w.bx - w.ax, dz = w.bz - w.az
        let len = (dx * dx + dz * dz).squareRoot()
        guard len > 0 else { return [] }
        var runs: [(Double, Double)] = []
        var cursor = 0.0
        for g in w.gaps.sorted(by: { $0.0 < $1.0 }) {
            if g.0 > cursor { runs.append((cursor, g.0)) }
            cursor = max(cursor, g.1)
        }
        if cursor < len { runs.append((cursor, len)) }
        return runs.map { r in
            let mid = (r.0 + r.1) / 2
            return WallPiece(cx: w.ax + dx / len * mid, cz: w.az + dz / len * mid, length: r.1 - r.0,
                             alongX: abs(dx) >= abs(dz), h: w.h, glass: w.glass, from: r.0, to: r.1)
        }
    }

    /// Window centres on a tall outer wall's inside face (build.ts: every 3 m from 1.4 m into each stretch).
    public static func windows(of w: Wall) -> [(x: Double, z: Double, angle: Double)] {
        guard w.outer && w.h > 1 else { return [] }
        let ang = w.angle
        let t = thickness(of: w)
        let off = t / 2 + 0.01
        var out: [(x: Double, z: Double, angle: Double)] = []
        for p in pieces(of: w) {
            var d = p.from + 1.4
            while d < p.to - 1 {
                let wx = w.ax + cos(ang) * d, wz = w.az + sin(ang) * d
                if ang == 0 { out.append((x: wx, z: wz + off, angle: ang)) } else { out.append((x: wx + off, z: wz, angle: ang)) }
                d += 3
            }
        }
        return out
    }

    // MARK: desks

    /// A desk and the person's seat at it. `face` is the angle they look along (0 = towards -z).
    public struct DeskSpot: Equatable {
        public let key: String
        public let room: String
        public let x: Double, z: Double
        public let face: Double
        public let seat: Double
        public let deskX: Double, deskZ: Double, deskRot: Double
        public var open: Bool { room == "workspace" }
    }

    /// Desks in the order they are given out: the workspace first, then the offices.
    public static let desks: [DeskSpot] = {
        var out: [DeskSpot] = []
        for z in [-10.2, -7.2, -4.4] {
            for x in [1.6, 4.8, 8.0, 11.2, 14.4] {
                out.append(DeskSpot(key: "desk-\(out.count)", room: "workspace", x: x, z: z + 0.78, face: 0, seat: 0.5,
                                    deskX: x, deskZ: z, deskRot: 0))
            }
        }
        out.append(DeskSpot(key: "desk-dev-0", room: "devoffice", x: -16.2, z: -8.5, face: -Double.pi / 2, seat: 0.5,
                            deskX: -15.4, deskZ: -8.5, deskRot: -Double.pi / 2))
        out.append(DeskSpot(key: "desk-dev-1", room: "devoffice", x: -16.2, z: -5.0, face: -Double.pi / 2, seat: 0.5,
                            deskX: -15.4, deskZ: -5.0, deskRot: -Double.pi / 2))
        out.append(DeskSpot(key: "desk-off-0", room: "office2", x: 16.4, z: 3.6, face: Double.pi / 2, seat: 0.5,
                            deskX: 15.6, deskZ: 3.6, deskRot: Double.pi / 2))
        return out
    }()

    /// The boardroom table, for the room's one landmark.
    public static let boardTable = (x: -6.0, z: -7.0, w: 1.8, d: 5.4)

    /// A point `a` to the right and `b` towards the person, from a desk's centre, turned by the desk's rotation.
    public static func along(x: Double, z: Double, rot: Double, a: Double, b: Double) -> (x: Double, z: Double) {
        (x + cos(rot) * a + sin(rot) * b, z - sin(rot) * a + cos(rot) * b)
    }

    // MARK: people

    public struct Look: Equatable {
        public var skin: String, hair: String, shirt: String, pants: String
        public var style: Int
    }

    static let skins = ["#f2c9a6", "#e2ad84", "#c98f63", "#a96f48", "#8b5735", "#6c4026"]
    static let hairs = ["#1a1310", "#2d1e14", "#4a3020", "#6e4428", "#b9843f", "#d8cdbd", "#38373f"]
    static let shirts = ["#e4572e", "#3a86ff", "#2bb38a", "#d99a1e", "#9b5de5", "#ef476f", "#00a6a6", "#e07a5f",
                         "#4361ee", "#5f9e3f", "#f3722c", "#b06ae8"]
    static let pantsList = ["#2b2d42", "#3d405b", "#22333b", "#4a4e69", "#5c4033", "#1f2421"]

    /// FNV-1a over the id's UTF-16 units, as look.ts hash().
    public static func hash(_ s: String) -> UInt32 {
        var h: UInt32 = 2166136261
        for u in s.utf16 { h = (h ^ UInt32(u)) &* 16777619 }
        return h
    }

    /// Atlas, the host: a navy jacket, and a soft ring over its head in Atlas's colour (look.ts ATLAS_LOOK).
    public static let atlasLook = Look(skin: "#c98f63", hair: "#1a1310", shirt: "#26305e", pants: "#1b2140", style: 0)
    public static let atlasRingHex = "#8b9cff"

    /// The same agent always wears the same colours (look.ts lookFor).
    public static func lookFor(_ id: String) -> Look {
        let h = Int(hash(id))
        return Look(skin: skins[h % skins.count], hair: hairs[(h >> 4) % hairs.count],
                    shirt: shirts[(h >> 9) % shirts.count], pants: pantsList[(h >> 14) % pantsList.count],
                    style: (h >> 19) % 4)
    }

    public enum Pose: String, Equatable { case stand, walk, sit, type, doze, wait, coffee, play, host }

    /// What a desk's person does, by state.
    public static func pose(for state: OfficeDeskState) -> Pose {
        switch state {
        case .working, .helping: return .type
        case .waiting: return .wait
        case .quiet: return .doze
        case .done, .idle: return .sit
        }
    }

    /// Joint angles (radians) for a pose at time t, as people.ts pose(). `still`: no idle movement.
    public struct PoseAngles: Equatable {
        public var bodyY = 0.0, torsoY = 0.0
        public var torsoX = 0.0, headX = 0.0, headY = 0.0
        public var armLx = 0.0, armLz = 0.0, armRx = 0.0, armRz = 0.0
        public var legLx = 0.0, legLz = 0.0, legRx = 0.0, legRz = 0.0
    }

    public static let hip = 0.78

    public static func angles(_ p: Pose, time: Double, phase: Double, seat: Double, still: Bool) -> PoseAngles {
        let tt = still ? 0 : time + phase
        var a = PoseAngles()
        let sits = p == .sit || p == .type || p == .doze || p == .wait
        a.bodyY = sits ? seat - hip + 0.02 : 0
        if sits {
            a.legLx = -1.42; a.legRx = -1.42
            a.legLz = 0.05; a.legRz = -0.05
        }
        switch p {
        case .walk:
            let s = sin(tt * 9)
            a.legLx = s * 0.6; a.legRx = -s * 0.6
            a.armLx = -s * 0.5; a.armRx = s * 0.5
            a.bodyY = abs(cos(tt * 9)) * 0.04
        case .type:
            a.armLx = -1.25 + sin(tt * 13) * 0.07
            a.armRx = -1.25 + sin(tt * 13 + 2) * 0.07
            a.armLz = 0.12; a.armRz = -0.12
            a.torsoX = 0.08
            a.headX = -0.06 + sin(tt * 1.3) * 0.03
            a.headY = sin(tt * 0.4) * 0.12
        case .doze:
            a.armLx = -1.05; a.armRx = -1.05
            a.torsoX = 0.28
            a.headX = 0.5 + sin(tt * 0.9) * 0.04
        case .wait:
            let wave = max(0, sin(tt * 0.9))
            a.armRx = -0.3 - wave * 2.5
            a.armRz = -wave * 0.25 + sin(tt * 7) * 0.12 * wave
            a.armLx = -0.9
            a.headY = sin(tt * 0.5) * 0.2
        case .sit:
            a.armLx = -0.55; a.armRx = -0.55
            a.headY = sin(tt * 0.35) * 0.35
            a.torsoX = -0.06
        case .coffee:
            let sip = max(0, sin(tt * 0.6) * 1.6 - 0.6)
            a.armRx = -0.9 - min(1, sip) * 1.1
            a.armRz = 0.25
            a.headX = -min(1, sip) * 0.15
            a.torsoY = sin(tt * 1.6) * 0.008
        case .play:
            a.torsoX = 0.3
            a.armLx = -1.1 + sin(tt * 2.2) * 0.12
            a.armRx = -1.1 - sin(tt * 2.2) * 0.12
            a.headX = -0.25
        case .host:
            a.armLz = 0.12
            a.armRx = -0.4 + sin(tt * 0.8) * 0.25
            a.armRz = -0.2
            a.headY = sin(tt * 0.3) * 0.4
            a.torsoY = sin(tt * 1.6) * 0.008
        case .stand:
            a.torsoY = sin(tt * 1.6) * 0.008
            a.armLz = 0.06; a.armRz = -0.06
        }
        return a
    }

    // MARK: monitors

    /// The colour a monitor shows for what the desk is doing (engine.ts SCREEN_COLOR, plus the dark ones).
    public static func screenHex(_ s: OfficeScreen) -> String {
        switch s {
        case .code: return "#8b9cff"
        case .term: return "#3ddc84"
        case .read: return "#e6e9f5"
        case .web: return "#9cc2ff"
        case .team, .plug: return "#c77dff"
        case .list: return "#f2e6c2"
        case .think: return "#8b9cff"
        case .wait: return "#ff9f0a"
        case .done: return "#30d158"
        case .idle: return "#5c6199"
        case .off: return "#15161c"
        }
    }

    /// How bright a monitor is: a waiting one pulses; a still picture is steady.
    public static func screenGlow(_ s: OfficeScreen, time: Double, still: Bool) -> Double {
        s == .wait && !still ? 0.75 + 0.25 * sin(time * 5) : 1
    }

    /// The marker over a head: orange when it needs you, green when it is done.
    public static func markerHex(_ state: OfficeDeskState) -> String? {
        switch state {
        case .waiting: return "#ff9f0a"
        case .done: return "#30d158"
        default: return nil
        }
    }

    // MARK: scene colours

    public struct Sky: Equatable {
        public let background: String
        public let ambient: String
        public let ambientIntensity: Double
        public let sun: String
        public let sunIntensity: Double
        public let ground: String
    }

    /// Quiet's dark appearance is the web's night; light is its day (build look + engine applyTheme).
    public static func sky(dark: Bool) -> Sky {
        dark
            ? Sky(background: "#0b0e16", ambient: "#b8a48c", ambientIntensity: 900, sun: "#9db2ff", sunIntensity: 350, ground: "#1b281d")
            : Sky(background: "#cfdbe3", ambient: "#ffffff", ambientIntensity: 850, sun: "#fff1dc", sunIntensity: 1100, ground: "#7fa26a")
    }

    /// Window glass: dark blue at night, sky by day (build.ts windows, engine applyTheme).
    public static func windowHex(dark: Bool) -> String { dark ? "#1d2846" : "#a9cbe6" }
    /// Trees: the web's foliage colours.
    public static func foliageHex(dark: Bool) -> String { dark ? "#1d4529" : "#3f7a45" }

    // MARK: camera

    /// The camera orbits a point. It opens as the desktop's Overview does: the whole building, seen from the front
    /// right (azimuth 0.5), higher up on a tall narrow screen (polar 0.58) than on a wide one (0.84). Limits are the
    /// web's polar range (0.2 to 1.32), a turn that keeps the low walls towards the viewer, and a zoom around the
    /// distance that fits the building.
    public struct Orbit: Equatable {
        public static let fov = 32.0
        public static let minPolar = 0.2
        public static let maxPolar = 1.32
        public static let minAzimuth = -0.6
        public static let maxAzimuth = 1.6

        public var azimuth: Double
        public var polar: Double
        public var distance: Double
        public var fit: Double

        /// engine.ts preset("overview"): the box (-18.5,0,-12.5) to (19.5,2.3,12.5), looked at from its centre at floor level.
        public static let box = (x0: -18.5, x1: 19.5, y0: 0.0, y1: 2.3, z0: -12.5, z1: 12.5)
        public static let target = (x: 0.5, y: 0.0, z: 0.0)

        public init(aspect: Double) {
            let narrow = aspect < 1
            azimuth = 0.5
            polar = narrow ? 0.58 : 0.84
            fit = Orbit.fitDistance(azimuth: azimuth, polar: polar, aspect: aspect)
            distance = fit
        }

        /// True when every corner of the building is inside the view, as engine.ts does by projecting them.
        static func fits(distance d: Double, azimuth: Double, polar: Double, aspect: Double) -> Bool {
            let dir = (x: sin(polar) * sin(azimuth), y: cos(polar), z: sin(polar) * cos(azimuth))
            let cam = (x: target.x + dir.x * d, y: target.y + dir.y * d, z: target.z + dir.z * d)
            // forward looks at the target, right = forward x up, up2 = right x forward
            let f = (x: -dir.x, y: -dir.y, z: -dir.z)
            var r = (x: -f.z, y: 0.0, z: f.x)
            let rl = (r.x * r.x + r.z * r.z).squareRoot()
            guard rl > 1e-9 else { return false }
            r = (x: r.x / rl, y: 0, z: r.z / rl)
            let u = (x: r.y * f.z - r.z * f.y, y: r.z * f.x - r.x * f.z, z: r.x * f.y - r.y * f.x)
            let t = tan(fov * Double.pi / 180 / 2)
            let narrow = aspect < 1
            let marginY = 1.0
            let marginX = narrow ? 1.16 : 1.0
            for x in [box.x0, box.x1] { for y in [box.y0, box.y1] { for z in [box.z0, box.z1] {
                let v = (x: x - cam.x, y: y - cam.y, z: z - cam.z)
                let depth = v.x * f.x + v.y * f.y + v.z * f.z
                guard depth > 0.1 else { return false }
                let px = (v.x * r.x + v.y * r.y + v.z * r.z) / depth / (t * max(aspect, 0.05))
                let py = (v.x * u.x + v.y * u.y + v.z * u.z) / depth / t
                if abs(px) > marginX || abs(py) > marginY { return false }
            } } }
            return true
        }

        /// The distance at which the whole building just fits the view (a binary search, as the web's).
        public static func fitDistance(azimuth: Double, polar: Double, aspect: Double) -> Double {
            var lo = 3.0, hi = 260.0
            for _ in 0..<24 {
                let d = (lo + hi) / 2
                if fits(distance: d, azimuth: azimuth, polar: polar, aspect: aspect) { hi = d } else { lo = d }
            }
            return hi
        }

        public mutating func clamp() {
            azimuth = min(max(azimuth, Orbit.minAzimuth), Orbit.maxAzimuth)
            polar = min(max(polar, Orbit.minPolar), Orbit.maxPolar)
            distance = min(max(distance, fit * 0.3), fit * 1.3)
        }

        public mutating func drag(dx: Double, dy: Double) {
            azimuth -= dx * 0.008
            polar -= dy * 0.006
            clamp()
        }

        public mutating func zoom(by scale: Double) {
            guard scale > 0 else { return }
            distance /= scale
            clamp()
        }

        public var position: (x: Double, y: Double, z: Double) {
            let d = distance
            return (Orbit.target.x + d * sin(polar) * sin(azimuth), Orbit.target.y + d * cos(polar),
                    Orbit.target.z + d * sin(polar) * cos(azimuth))
        }
    }

    // MARK: picking

    /// The closest candidate to a tap, within `radius` points. Candidates are screen points, in order; nil
    /// entries (empty desks) are skipped. Ties go to the nearer to the camera (smaller depth).
    public static func pick(tap: (x: Double, y: Double), candidates: [(x: Double, y: Double, depth: Double)?],
                            radius: Double) -> Int? {
        var best: (i: Int, d: Double, depth: Double)?
        for (i, c) in candidates.enumerated() {
            guard let c = c else { continue }
            let d = ((c.x - tap.x) * (c.x - tap.x) + (c.y - tap.y) * (c.y - tap.y)).squareRoot()
            guard d <= radius else { continue }
            if let b = best, b.d < d - 0.5 || (abs(b.d - d) <= 0.5 && b.depth <= c.depth) { continue }
            best = (i, d, c.depth)
        }
        return best?.i
    }

    // MARK: pace

    /// Frames a second while on screen: the idle motions (typing, a waving hand) need no more.
    public static let framesPerSecond = 30

    /// Whether to draw on a timer. Hidden, inactive or Reduce Motion: no (a frame only when something changes).
    public static func shouldAnimate(visible: Bool, active: Bool, reduceMotion: Bool) -> Bool {
        visible && active && !reduceMotion
    }
}
