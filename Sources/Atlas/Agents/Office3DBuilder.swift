import SceneKit
import UIKit
import AtlasKit

/// What the building is made of once built. The static part is flattened into a handful of draw calls; the few pieces
/// that change (monitors, window glass, glowing things, night light, the boardroom screen) stay separate.
struct OfficeBuilt {
    let staticRoot: SCNNode
    let leafRoot: SCNNode
    let dynamicRoot: SCNNode
    let monitors: [SCNMaterial]
    let deskGlow: [SCNNode]
    let deskGlowMats: [SCNMaterial]
    let night: [SCNNode]
    let windowMat: SCNMaterial
    let glowMats: [SCNMaterial]
    let boardBig: SCNNode
    let boardSmall: SCNNode
}

/// Builds the CODIFY LABS building from AtlasKit's plan, piece by piece as the desktop's build.ts does, from boxes,
/// cones and balls: no textures, no shadows. Positions are metres, y is up; a box's y is its bottom, like build.ts.
final class OfficeBuilder {
    private var mats: [String: SCNMaterial] = [:]
    private var boxes: [String: SCNBox] = [:]
    private let s = SCNNode()          // flattened later
    private let dyn = SCNNode()        // stays as it is
    private let leaves = SCNNode()     // flattened on its own so the foliage colour can change
    private var monitors: [SCNMaterial] = []
    private var deskGlow: [SCNNode] = []
    private var deskGlowMats: [SCNMaterial] = []
    private var night: [SCNNode] = []
    private var glowMats: [SCNMaterial] = []

    // build.ts C
    private let wallIn = "#e7ddcc", wallOut = "#5d4636", wallTop = "#2a211b", frame = "#3a2f28"
    private let deskC = "#d8c3a0", deskDark = "#6b4a33", metal = "#30323a", chairC = "#262a33", divider = "#3f6266"
    private let sofaC = "#5a6b8c", sofa2 = "#a2533d", cushion = "#e3d6c1", rugC = "#8a3b34", rug2 = "#2f4f5f"
    private let plantC = "#3f8a4c", plant2 = "#2f6e3c", pot = "#c9b79a", counter = "#f0ebe2", cabinet = "#3d4a57"
    private let fridge = "#d9dde2", felt = "#1f7a4d", woodC = "#8b5a3c", red = "#c0392b"
    private let books = ["#c0392b", "#2b6cb0", "#d69e2e", "#2f855a", "#805ad5", "#e2e8f0"]

    static func color(_ hex: String) -> UIColor {
        let v = OfficeArt.hex(hex)
        return UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    private func vec(_ x: Double, _ y: Double, _ z: Double) -> SCNVector3 { SCNVector3(Float(x), Float(y), Float(z)) }

    func mat(_ hex: String, alpha: CGFloat = 1) -> SCNMaterial {
        let key = "\(hex)|\(alpha)"
        if let m = mats[key] { return m }
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = OfficeBuilder.color(hex).withAlphaComponent(alpha)
        if alpha < 1 { m.isDoubleSided = true; m.writesToDepthBuffer = false }
        mats[key] = m
        return m
    }

    func constantMat(_ hex: String) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = OfficeBuilder.color(hex)
        return m
    }

    // MARK: primitives

    /// A box whose bottom is at y.
    @discardableResult
    private func box(_ hex: String, _ w: Double, _ h: Double, _ d: Double, _ x: Double, _ y: Double, _ z: Double,
                     rot: Double = 0, alpha: CGFloat = 1, into: SCNNode? = nil, material: SCNMaterial? = nil) -> SCNNode {
        let key = "\(w)|\(h)|\(d)|\(hex)|\(alpha)|\(material == nil ? 0 : 1)"
        let g: SCNBox
        if material == nil, let cached = boxes[key] { g = cached } else {
            g = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(d), chamferRadius: 0)
            g.firstMaterial = material ?? mat(hex, alpha: alpha)
            if material == nil { boxes[key] = g }
        }
        let n = SCNNode(geometry: g)
        n.position = vec(x, y + h / 2, z)
        n.eulerAngles.y = Float(rot)
        (into ?? s).addChildNode(n)
        return n
    }

    /// A box that glows (stays a separate node so night can brighten it).
    private func glowBox(_ hex: String, _ w: Double, _ h: Double, _ d: Double, _ x: Double, _ y: Double, _ z: Double) {
        let m = constantMat(hex)
        glowMats.append(m)
        box(hex, w, h, d, x, y, z, into: dyn, material: m)
    }

    /// build.ts cyl(): radiusTop, radiusBottom, height, segments; y is the bottom.
    private func cyl(_ hex: String, _ r0: Double, _ r1: Double, _ h: Double, _ seg: Int, _ x: Double, _ y: Double, _ z: Double,
                     rotZ: Double = 0, centred: Bool = false, into: SCNNode? = nil, material: SCNMaterial? = nil) {
        let g = SCNCone(topRadius: CGFloat(r0), bottomRadius: CGFloat(r1), height: CGFloat(h))
        g.radialSegmentCount = seg
        g.firstMaterial = material ?? mat(hex)
        let n = SCNNode(geometry: g)
        n.position = vec(x, centred ? y : y + h / 2, z)
        n.eulerAngles.z = Float(rotZ)
        (into ?? s).addChildNode(n)
    }

    /// A low-poly ball, centred at y.
    private func ball(_ hex: String, _ r: Double, _ x: Double, _ y: Double, _ z: Double, seg: Int = 6) {
        let g = SCNSphere(radius: CGFloat(r))
        g.segmentCount = seg
        g.firstMaterial = mat(hex)
        let n = SCNNode(geometry: g)
        n.position = vec(x, y, z)
        s.addChildNode(n)
    }

    // MARK: furniture pieces

    private func chair(_ x: Double, _ z: Double, _ rot: Double, plain: Bool = false) {
        let bx = sin(rot), bz = cos(rot)
        let col = plain ? "#3b3f4a" : chairC
        cyl(metal, 0.04, 0.04, 0.42, 6, x, 0, z)
        if !plain { cyl(metal, 0.26, 0.26, 0.04, 5, x, 0, z) }
        box(col, 0.5, 0.08, 0.48, x, 0.42, z, rot: rot)
        box(col, 0.48, 0.55, 0.07, x + bx * 0.24, 0.5, z + bz * 0.24, rot: rot)
    }

    private func plant(_ x: Double, _ z: Double, _ h: Double) {
        cyl(pot, 0.2, 0.16, 0.4, 8, x, 0, z)
        ball(plantC, 0.36 * h, x, 0.55 + 0.3 * h, z)
        ball(plant2, 0.28 * h, x + 0.1, 0.85 + 0.5 * h, z - 0.05)
    }

    private func rug(_ x: Double, _ z: Double, _ w: Double, _ d: Double, _ hex: String) {
        box(hex, w, 0.015, d, x, 0.008, z)
        box(cushion, w - 0.5, 0.017, 0.06, x, 0.008, z - d / 2 + 0.3)
        box(cushion, w - 0.5, 0.017, 0.06, x, 0.008, z + d / 2 - 0.3)
    }

    private func sofa(_ x: Double, _ z: Double, _ rot: Double, _ len: Double, _ hex: String) {
        let bx = sin(rot), bz = cos(rot)
        let ax = cos(rot), az = -sin(rot)
        box(hex, len, 0.42, 0.9, x, 0, z, rot: rot)
        box(hex, len, 0.48, 0.22, x + bx * 0.36, 0.4, z + bz * 0.36, rot: rot)
        for e in [-1.0, 1.0] {
            box(hex, 0.2, 0.62, 0.9, x + ax * e * (len / 2 - 0.1), 0, z + az * e * (len / 2 - 0.1), rot: rot)
        }
        for k in 0..<Int((len / 1.1).rounded()) {
            let off = -len / 2 + 0.55 + Double(k) * 1.1
            box(cushion, 0.4, 0.36, 0.1, x + ax * off + bx * 0.22, 0.48, z + az * off + bz * 0.22, rot: rot)
        }
    }

    private func shelf(_ x: Double, _ z: Double, _ w: Double, _ rot: Double) {
        let ax = cos(rot), az = -sin(rot)
        box(woodC, w, 1.9, 0.36, x, 0, z, rot: rot)
        var k = 0
        var y = 0.25
        while y < 1.8 {
            var a = -w / 2 + 0.15
            while a < w / 2 - 0.15 {
                let c = books[(k * 7 + Int((y * 10).rounded(.down))) % books.count]
                k += 1
                let hh = 0.26 + Double((k * 13) % 7) * 0.015
                box(c, 0.1, hh, 0.26, x + ax * a + sin(rot) * 0.06, y, z + az * a + cos(rot) * 0.06, rot: rot)
                a += 0.13
            }
            y += 0.45
        }
    }

    private func desk(_ d: Office3D.DeskSpot) {
        let x = d.deskX, z = d.deskZ, rot = d.deskRot
        let fx = sin(rot), fz = cos(rot)
        func along(_ a: Double, _ b: Double) -> (x: Double, z: Double) { Office3D.along(x: x, z: z, rot: rot, a: a, b: b) }
        box(deskC, 1.5, 0.05, 0.78, x, 0.72, z, rot: rot)
        for (a, b) in [(-0.68, -0.33), (0.68, -0.33), (-0.68, 0.33), (0.68, 0.33)] {
            let p = along(a, b)
            box(metal, 0.05, 0.72, 0.05, p.x, 0, p.z, rot: rot)
        }
        if d.open { let p = along(0, -0.42); box(divider, 1.5, 0.5, 0.05, p.x, 0.74, p.z, rot: rot) }
        let m = along(0, -0.2)
        box(metal, 0.06, 0.2, 0.06, m.x, 0.77, m.z, rot: rot)
        box(metal, 0.22, 0.02, 0.16, m.x, 0.77, m.z, rot: rot)
        box("#1b1d22", 0.66, 0.42, 0.04, m.x, 0.95, m.z, rot: rot)
        let plane = SCNPlane(width: 0.6, height: 0.36)
        let sm = constantMat(Office3D.screenHex(.off))
        plane.firstMaterial = sm
        let sn = SCNNode(geometry: plane)
        sn.position = vec(m.x + fx * 0.022, 1.16, m.z + fz * 0.022)
        sn.eulerAngles.y = Float(rot)
        dyn.addChildNode(sn)
        monitors.append(sm)
        let k = along(0, 0.12)
        box("#d9dbe0", 0.44, 0.02, 0.14, k.x, 0.77, k.z, rot: rot)
        let c = along(0.5, 0.05)
        cyl("#f4f1ea", 0.04, 0.04, 0.09, 8, c.x, 0.77, c.z)
        // the light the screen throws on the desk, only while someone works there at night
        let gp = SCNPlane(width: 1.1, height: 0.7)
        gp.cornerRadius = 0.3
        gp.cornerSegmentCount = 4
        let gm = SCNMaterial()
        gm.lightingModel = .constant
        gm.diffuse.contents = OfficeBuilder.color("#8b9cff")
        gm.blendMode = .add
        gm.writesToDepthBuffer = false
        gm.transparency = 0.4
        gp.firstMaterial = gm
        let gn = SCNNode(geometry: gp)
        gn.position = vec(m.x + fx * 0.25, 0.77, m.z + fz * 0.25)
        gn.eulerAngles = SCNVector3(-Float.pi / 2, Float(rot), 0)
        gn.renderingOrder = 5
        gn.isHidden = true
        dyn.addChildNode(gn)
        deskGlow.append(gn)
        deskGlowMats.append(gm)
        let h = along(0, 0.78)
        chair(h.x, h.z, rot)
    }

    private func floorPool(_ p: OfficeScenery.Pool) -> SCNNode {
        // Three stacked discs that add up to a soft pool, no texture
        let group = SCNNode()
        for (k, f) in [1.0, 0.68, 0.36].enumerated() {
            let size = p.size * f
            let g = SCNPlane(width: CGFloat(size), height: CGFloat(size))
            g.cornerRadius = CGFloat(size / 2)
            g.cornerSegmentCount = 10
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = OfficeBuilder.color(p.hex)
            m.blendMode = .add
            m.writesToDepthBuffer = false
            m.transparency = CGFloat(p.opacity * (k == 0 ? 0.4 : 0.3))
            g.firstMaterial = m
            let n = SCNNode(geometry: g)
            n.eulerAngles.x = -Float.pi / 2
            n.position = vec(p.x, 0.03 + Double(k) * 0.002, p.z)
            n.renderingOrder = 1
            group.addChildNode(n)
        }
        return group
    }

    // MARK: text

    /// Text from the system font, left-aligned at the node's origin, no wider than maxW metres.
    static func textNode(_ string: String, size: Double, maxW: Double, hex: String, weight: UIFont.Weight = .bold) -> SCNNode {
        let t = SCNText(string: string, extrusionDepth: 0.01)
        t.font = UIFont.systemFont(ofSize: 10, weight: weight)
        t.flatness = 0.3
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color(hex)
        t.firstMaterial = m
        let n = SCNNode(geometry: t)
        fit(n, size: size, maxW: maxW)
        return n
    }

    static func setText(_ n: SCNNode, _ string: String, size: Double, maxW: Double) {
        guard let t = n.geometry as? SCNText else { return }
        if (t.string as? String) == string { return }
        t.string = string
        fit(n, size: size, maxW: maxW)
    }

    private static func fit(_ n: SCNNode, size: Double, maxW: Double) {
        n.pivot = SCNMatrix4Identity
        let (lo, hi) = n.boundingBox
        let w = Double(hi.x - lo.x)
        let k = w > 0 ? min(size / 10, maxW / w) : size / 10
        n.pivot = SCNMatrix4MakeTranslation(lo.x, lo.y, 0)
        n.scale = SCNVector3(Float(k), Float(k), Float(k))
    }

    // MARK: the building

    func build() -> OfficeBuilt {
        // the slab the building stands on, the path and the lawn's edge
        box("#3a3632", 36.8, 0.12, 24.8, 0, -0.125, 0)
        box("#8f8a80", 13, 0.04, 2.6, 24.6, -0.03, -0.5)
        box("#8f8a80", 2.6, 0.04, 40, 32.4, -0.03, 2)

        for r in Office3D.rooms {
            box(Office3D.floorHex(r.floor), r.x1 - r.x0, 0.04, r.z1 - r.z0, (r.x0 + r.x1) / 2, -0.035, (r.z0 + r.z1) / 2)
        }

        // walls, with their doorways, glass walls and windows
        let windowMat = constantMat(Office3D.windowHex(dark: false))
        for w in Office3D.walls {
            let ang = w.angle, h = w.h, t = Office3D.thickness(of: w)
            for p in Office3D.pieces(of: w) {
                let mid = (p.from + p.to) / 2, l = p.length
                let x = w.ax + cos(ang) * mid, z = w.az + sin(ang) * mid
                if w.glass {
                    box(wallIn, l, 0.5, t, x, 0, z, rot: -ang)
                    box("#9fc3d6", l, h - 0.5, 0.04, x, 0.5, z, rot: -ang, alpha: 0.18)
                    for e in [p.from, p.to] { box(frame, 0.08, h, 0.16, w.ax + cos(ang) * e, 0, w.az + sin(ang) * e, rot: -ang) }
                    box(frame, l, 0.06, 0.16, x, h - 0.06, z, rot: -ang)
                    continue
                }
                box(w.outer && h <= 1 ? wallOut : wallIn, l, h, t, x, 0, z, rot: -ang)
                box(wallTop, l + 0.01, 0.03, t + 0.01, x, h, z, rot: -ang)
            }
            for win in Office3D.windows(of: w) {
                box(frame, 1.9, 0.06, 0.06, win.x, 0.87, win.z, rot: -win.angle)
                box(frame, 0.05, 1.1, 0.05, win.x, 0.9, win.z, rot: -win.angle)
                box(frame, 1.8, 1.1, 0.02, win.x, 0.9, win.z, rot: -win.angle, into: dyn, material: windowMat)
            }
        }

        // workspace: rows of desks with dividers, whiteboard, printer
        for d in Office3D.desks { desk(d) }
        box("#f7f7f2", 0.06, 1.1, 2.6, 17.75, 0.9, -7.2)
        box(frame, 0.08, 0.06, 2.7, 17.72, 0.86, -7.2)
        for (y, c) in [(1.6, "#3a86ff"), (1.4, "#e4572e"), (1.2, "#2bb38a")] { box(c, 0.07, 0.03, 0.9 + y * 0.3, 17.7, y, -7.6) }
        box("#d6d8dc", 0.7, 0.9, 0.6, 17.3, 0, -11.2)
        box("#3a3d44", 0.6, 0.1, 0.5, 17.3, 0.9, -11.2)
        for (x, z) in [(-0.4, -11.4), (17.4, -2.6), (6.4, -11.5), (9.6, -11.5)] { plant(x, z, 1) }

        // boardroom: the long table, its chairs, the screen and the cabinet under it
        let t = Office3D.boardTable
        box(deskDark, t.w, 0.08, t.d, t.x, 0.72, t.z)
        box(metal, 0.3, 0.72, t.d - 1.2, t.x, 0, t.z)
        for i in 0..<4 {
            let z = -8.9 + Double(i) * 1.3
            chair(-7.45, z, -Double.pi / 2, plain: true)
            chair(-4.55, z, Double.pi / 2, plain: true)
        }
        chair(-6, -3.7, 0, plain: true)
        box("#101114", 3.3, 1.9, 0.08, -6, 0.65, -11.8)
        let tv = SCNPlane(width: 3.1, height: 1.74)
        tv.firstMaterial = constantMat("#0d1020")
        let tvn = SCNNode(geometry: tv)
        tvn.position = vec(-6, 1.6, -11.75)
        dyn.addChildNode(tvn)
        let brand = OfficeBuilder.textNode("CODIFY LABS", size: 0.34, maxW: 2.0, hex: "#f4f1ea", weight: .black)
        brand.position = vec(-7.45, 2.1, -11.73)
        dyn.addChildNode(brand)
        let dot = SCNPlane(width: 0.1, height: 0.1)
        dot.firstMaterial = constantMat("#ec6636")
        let dotn = SCNNode(geometry: dot)
        dotn.position = vec(-5.2, 2.2, -11.73)
        dyn.addChildNode(dotn)
        let big = OfficeBuilder.textNode("All quiet", size: 0.4, maxW: 2.8, hex: "#ffffff", weight: .semibold)
        big.position = vec(-7.45, 1.45, -11.73)
        dyn.addChildNode(big)
        let small = OfficeBuilder.textNode("Atlas is hosting", size: 0.24, maxW: 2.8, hex: "#b9bccb", weight: .regular)
        small.position = vec(-7.45, 1.0, -11.73)
        dyn.addChildNode(small)
        box(deskDark, 2.6, 0.5, 0.45, -6, 0, -11.55)
        plant(-10.4, -11.4, 1.2)
        plant(-1.6, -11.4, 1.2)
        plant(-10.4, -2.6, 0.9)

        // developer office: a rug, shelves, a sofa
        rug(-14.5, -6.8, 4.2, 6, rug2)
        shelf(-14.5, -11.75, 3.6, 0)
        box(sofa2, 1.0, 0.45, 0.9, -12.0, 0, -10.6)
        box(sofa2, 1.0, 0.5, 0.2, -12.0, 0.4, -11.0)
        plant(-11.6, -2.6, 1.1)
        plant(-17.4, -2.6, 0.9)

        // hall: a plant, a bench, the door mat
        plant(-17.3, -0.5, 1.2)
        box(woodC, 2.2, 0.42, 0.5, -3.8, 0, 0.55)
        box("#3b3530", 0.06, 0.02, 2.0, 17.6, 0, -0.5)
        box("#5a4a3f", 1.4, 0.02, 2.2, 17.0, 0, -0.5)
        plant(9.0, -1.6, 1.0)

        // kitchen: counter, coffee machine, fridge, island with stools, dining table
        box(cabinet, 0.72, 0.88, 8.6, -17.5, 0, 6.6)
        box(counter, 0.78, 0.06, 8.7, -17.48, 0.88, 6.6)
        box(cabinet, 0.4, 0.7, 8.6, -17.65, 1.5, 6.6)
        box(red, 0.38, 0.42, 0.34, -17.45, 0.94, 3.9)
        box("#1c1c22", 0.3, 0.06, 0.2, -17.3, 1.2, 3.9)
        cyl("#f4f1ea", 0.05, 0.05, 0.1, 8, -17.25, 0.94, 4.5)
        box(fridge, 0.8, 1.95, 0.75, -17.5, 0, 1.6)
        box("#a9afb6", 0.04, 0.5, 0.04, -17.08, 0.9, 1.85)
        box("#9aa0a6", 0.5, 0.04, 0.4, -17.45, 0.9, 8.6)
        box(cabinet, 0.9, 0.95, 2.6, -14.7, 0, 6.7)
        box(counter, 1.05, 0.05, 2.75, -14.7, 0.95, 6.7)
        for z in [6.1, 7.3] {
            cyl(metal, 0.05, 0.05, 0.66, 6, -13.9, 0, z)
            cyl("#c9b79a", 0.2, 0.2, 0.06, 10, -13.9, 0.66, z)
        }
        box("#e8c25a", 0.24, 0.12, 0.24, -14.7, 1.0, 6.0)
        box(woodC, 2.0, 0.06, 1.0, -12.5, 0.72, 10.3)
        box(metal, 0.08, 0.72, 0.08, -13.3, 0, 10.3)
        box(metal, 0.08, 0.72, 0.08, -11.7, 0, 10.3)
        chair(-13.9, 10.3, -Double.pi / 2, plain: true)
        chair(-11.1, 10.3, Double.pi / 2, plain: true)
        chair(-12.5, 9.0, Double.pi, plain: true)
        plant(-9.6, 11.4, 1.1)
        plant(-9.6, 1.6, 0.8)

        // lounge: two sofas on a rug, an armchair, a screen, beanbags, a shelf, a floor lamp
        rug(-4.4, 7.6, 6.6, 5.4, rugC)
        sofa(-4.9, 10.7, 0, 3.6, sofaC)
        sofa(-8.3, 6.8, -Double.pi / 2, 2.6, sofaC)
        box(sofa2, 0.95, 0.42, 0.9, -1.6, 0, 9.9, rot: -0.6)
        box(sofa2, 0.95, 0.5, 0.22, -1.38, 0.4, 10.27, rot: -0.6)
        box(deskDark, 1.6, 0.4, 0.9, -4.7, 0, 7.3)
        box("#e8e2d6", 0.3, 0.03, 0.22, -4.4, 0.4, 7.2, rot: 0.3)
        box(deskDark, 3.0, 0.5, 0.5, -4.8, 0, 3.0)
        box("#101114", 2.2, 1.25, 0.06, -4.8, 0.6, 3.05)
        glowBox("#24304e", 2.06, 1.1, 0.02, -4.8, 0.68, 3.09)
        for (x, z, c) in [(0.6, 6.4, "#f2b134"), (1.2, 8.4, "#2bb38a")] { ball(c, 0.42, x + 0.15, 0.2, z, seg: 8) }
        shelf(2.7, 4.4, 2.4, -Double.pi / 2)
        cyl(metal, 0.03, 0.03, 1.5, 6, -8.4, 0, 10.9)
        do {
            let m = constantMat("#f6e7c8")
            glowMats.append(m)
            cyl("#f6e7c8", 0.18, 0.24, 0.3, 10, -8.4, 1.45, 10.9, into: dyn, material: m)
        }
        plant(2.3, 11.3, 1.3)

        // game room: pool table, arcades, foosball, sofa, dartboard
        box(woodC, 1.5, 0.12, 2.7, 7, 0.7, 6.5)
        box(felt, 1.3, 0.03, 2.5, 7, 0.82, 6.5)
        for (x, z) in [(6.4, 5.4), (7.6, 5.4), (6.4, 7.6), (7.6, 7.6)] { box(deskDark, 0.16, 0.7, 0.16, x, 0, z) }
        for (x, z, c) in [(6.9, 6.0, "#f4f1ea"), (7.2, 6.9, "#d69e2e"), (6.8, 7.2, "#c0392b"), (7.1, 7.4, "#2b6cb0")] {
            ball(c, 0.04, x, 0.88, z, seg: 5)
        }
        cyl("#c9a46c", 0.012, 0.012, 1.5, 4, 7.9, 0.84, 6.2)
        for z in [3.0, 4.2] {
            box("#2a2140", 0.75, 1.75, 0.8, 10.65, 0, z)
            glowBox("#c77dff", 0.04, 0.5, 0.6, 10.26, 1.05, z)
            glowBox("#ff4f7b", 0.06, 0.06, 0.7, 10.26, 1.68, z)
        }
        box(woodC, 1.3, 0.2, 0.7, 5.0, 0.62, 10.2)
        box(felt, 1.2, 0.02, 0.6, 5.0, 0.82, 10.2)
        for x in [4.5, 5.5] { box(metal, 0.1, 0.62, 0.6, x, 0, 10.2) }
        for x in [4.6, 4.9, 5.2, 5.5] { cyl("#c0c4cc", 0.015, 0.015, 1.1, 4, x, 0.75, 10.2) }
        box(sofaC, 2.2, 0.42, 0.85, 9.6, 0, 11.4)
        box(sofaC, 2.2, 0.45, 0.2, 9.6, 0.4, 11.75)
        cyl("#f4f1ea", 0.3, 0.3, 0.03, 16, 3.1, 1.5, 8.0, rotZ: Double.pi / 2, centred: true)
        cyl("#c0392b", 0.12, 0.12, 0.035, 12, 3.1, 1.5, 8.0, rotZ: Double.pi / 2, centred: true)
        plant(3.6, 1.6, 1.0)

        // private office and the restrooms
        rug(15.0, 3.8, 3.6, 3.4, "#5b4b7a")
        shelf(15.6, 1.25, 2.4, Double.pi)
        box(sofa2, 1.8, 0.42, 0.8, 12.4, 0, 5.6)
        box(sofa2, 1.8, 0.45, 0.2, 12.4, 0.4, 5.95)
        plant(17.4, 6.0, 1.0)
        box(counter, 2.6, 0.85, 0.6, 12.6, 0, 7.1)
        for x in [12.0, 13.2] { box("#c3c9cf", 0.42, 0.05, 0.34, x, 0.85, 7.1) }
        box("#cfd8e2", 2.4, 0.8, 0.04, 12.6, 1.2, 6.62)
        box("#d9d2c4", 3.5, 1.9, 0.06, 16.25, 0, 9.25)
        for z in [7.9, 10.6] {
            box("#f4f4f2", 0.5, 0.42, 0.65, 17.5, 0, z)
            box("#f4f4f2", 0.2, 0.5, 0.55, 17.75, 0.35, z)
        }

        // outside: trees, bushes, lamp posts, the sign
        let trunkGeo = SCNCone(topRadius: 0.14, bottomRadius: 0.2, height: 1.2)
        trunkGeo.radialSegmentCount = 6
        trunkGeo.firstMaterial = mat("#3b2a1e")
        let coneGeo = SCNCone(topRadius: 0, bottomRadius: 1.15, height: 1.9)
        coneGeo.radialSegmentCount = 7
        let foliage = mat(Office3D.foliageHex(dark: false))
        foliage.name = "foliage"
        coneGeo.firstMaterial = foliage
        for tr in OfficeScenery.trees {
            let sc = tr.scale
            let trunk = SCNNode(geometry: trunkGeo)
            trunk.position = vec(tr.x, 0.6 * sc, tr.z)
            trunk.scale = SCNVector3(Float(sc), Float(sc), Float(sc))
            s.addChildNode(trunk)
            for k in 0..<3 {
                let ks = sc * (1.25 - Double(k) * 0.3)
                let leaf = SCNNode(geometry: coneGeo)
                leaf.position = vec(tr.x, (1.6 + Double(k) * 1.05) * sc, tr.z)
                leaf.eulerAngles.y = Float(tr.turns[k])
                leaf.scale = SCNVector3(Float(ks), Float(ks), Float(ks))
                leaves.addChildNode(leaf)
            }
        }
        for b in OfficeScenery.bushes { ball("#24502f", 0.55, b.x, 0.35, b.z, seg: 5) }
        for p in OfficeScenery.lampPosts {
            cyl("#1c1c22", 0.06, 0.08, 3.2, 6, p.x, 0, p.z)
            glowBox("#fff1d0", 0.32, 0.22, 0.32, p.x, 3.15, p.z)
        }
        // the sign on the lawn
        let sign = SCNNode()
        sign.position = vec(24.5, 0, 4.4)
        sign.eulerAngles.y = 0.55
        box("#14120e", 5.4, 1.45, 0.3, 0, 0.225, 0, into: sign)
        box("#4a453e", 5.8, 0.24, 0.6, 0, 0, 0, into: sign)
        let word = OfficeBuilder.textNode("CODIFY LABS", size: 0.8, maxW: 4.4, hex: "#f6f3ed", weight: .black)
        word.position = vec(-2.3, 0.7, 0.17)
        sign.addChildNode(word)
        let sq = SCNPlane(width: 0.3, height: 0.3)
        sq.firstMaterial = constantMat("#ec6636")
        let sqn = SCNNode(geometry: sq)
        sqn.position = vec(2.35, 0.78, 0.17)
        sign.addChildNode(sqn)
        dyn.addChildNode(sign)

        // warm light at night
        for p in OfficeScenery.nightPools {
            let pool = floorPool(p)
            pool.isHidden = true
            dyn.addChildNode(pool)
            night.append(pool)
        }

        let flat = s.flattenedClone()
        let leafFlat = leaves.flattenedClone()
        return OfficeBuilt(staticRoot: flat, leafRoot: leafFlat, dynamicRoot: dyn, monitors: monitors, deskGlow: deskGlow,
                           deskGlowMats: deskGlowMats, night: night, windowMat: windowMat, glowMats: glowMats,
                           boardBig: big, boardSmall: small)
    }
}
