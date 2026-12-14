import SwiftUI
import SceneKit
import UIKit
import AtlasKit

/// The 3D Office, drawn natively with SceneKit (no web view, no texture files): the building and desks are
/// built from boxes, one character per agent sits at its desk doing what that agent does. It is the desktop
/// app's three.js office (apps/island/src/office/three) ported. Drag to turn, pinch to zoom, both within
/// limits; tap a character or a desk to open that agent. Drawing stops when the screen is not showing or
/// Reduce Motion is on. The numbers (plan, colours, poses, camera limits) live in AtlasKit's Office3D.
struct Office3DView: UIViewRepresentable {
    let desks: [OfficeDesk]
    let dark: Bool
    /// False when hidden, inactive or under Reduce Motion: no drawing on a timer, still poses.
    let animate: Bool
    let onPick: (Int) -> Void

    func makeCoordinator() -> Office3DCoordinator { Office3DCoordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = OfficeSCNView(frame: .zero)
        let c = context.coordinator
        view.antialiasingMode = .multisampling2X
        view.preferredFramesPerSecond = Office3D.framesPerSecond
        view.rendersContinuously = false
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = false
        view.isOpaque = true
        view.delegate = c
        view.isAccessibilityElement = false
        view.onLayout = { [weak c, weak view] size in
            if let c, let view { c.layout(size, in: view) }
        }
        c.attach(view)
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Office3DCoordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Office3DCoordinator.pinch(_:)))
        let tap = UITapGestureRecognizer(target: c, action: #selector(Office3DCoordinator.tap(_:)))
        for g in [pan, pinch, tap] as [UIGestureRecognizer] {
            g.delegate = c
            view.addGestureRecognizer(g)
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.onPick = onPick
        c.setSky(dark: dark)
        c.setAnimating(animate, in: view)
        c.apply(desks: desks)
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Office3DCoordinator) {
        view.isPlaying = false
        view.delegate = nil
        view.scene = nil
    }
}

final class OfficeSCNView: SCNView {
    var onLayout: ((CGSize) -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?(bounds.size)
    }
}

/// One seated character and what drives it.
private final class OfficePerson {
    let id: String
    let slot: Int
    var state: OfficeDeskState
    let phase: Double
    let root = SCNNode()
    let body = SCNNode()
    let hips = SCNNode()
    let torso = SCNNode()
    let head = SCNNode()
    let legL = SCNNode(), legR = SCNNode(), armL = SCNNode(), armR = SCNNode()
    var marker: SCNNode?

    init(id: String, slot: Int, state: OfficeDeskState, phase: Double) {
        self.id = id
        self.slot = slot
        self.state = state
        self.phase = phase
    }
}

final class Office3DCoordinator: NSObject, SCNSceneRendererDelegate, UIGestureRecognizerDelegate {
    var onPick: (Int) -> Void = { _ in }

    private weak var view: SCNView?
    private let scene = SCNScene()
    private let cameraNode = SCNNode()
    private let lookTarget = SCNNode()
    private let ambientNode = SCNNode()
    private let sunNode = SCNNode()
    private let staticRoot = SCNNode()
    private var orbit = Office3D.Orbit(aspect: 1)
    private var userMoved = false
    private var lastSize = CGSize.zero
    private var dark: Bool?
    private var animating = false
    private var pinchStart = 1.0

    private let lock = NSLock()
    private var people: [String: OfficePerson] = [:]
    private var screens: [OfficeScreen] = Array(repeating: .off, count: Office3D.desks.count)
    private var screenMats: [SCNMaterial] = []
    private var firstTime: TimeInterval?
    private var mats: [String: SCNMaterial] = [:]

    // MARK: setup

    func attach(_ view: SCNView) {
        self.view = view
        view.scene = scene
        scene.rootNode.addChildNode(cameraNode)
        let cam = SCNCamera()
        cam.fieldOfView = Office3D.Orbit.fov
        cam.zNear = 0.1
        cam.zFar = 400
        cameraNode.camera = cam
        lookTarget.position = SCNVector3(Float(Office3D.Orbit.target.x), Float(Office3D.Orbit.target.y), Float(Office3D.Orbit.target.z))
        scene.rootNode.addChildNode(lookTarget)
        let look = SCNLookAtConstraint(target: lookTarget)
        look.isGimbalLockEnabled = true
        cameraNode.constraints = [look]

        let amb = SCNLight()
        amb.type = .ambient
        ambientNode.light = amb
        scene.rootNode.addChildNode(ambientNode)
        let sun = SCNLight()
        sun.type = .directional
        sun.castsShadow = false  // shadows would redraw every frame; battery first
        sunNode.light = sun
        sunNode.position = SCNVector3(26, 40, 22)
        sunNode.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(sunNode)

        buildBuilding()
        placeCamera()
    }

    func setSky(dark: Bool) {
        guard self.dark != dark else { return }
        self.dark = dark
        let sky = Office3D.sky(dark: dark)
        scene.background.contents = color(sky.background)
        scene.fogColor = color(sky.background)
        scene.fogStartDistance = 70
        scene.fogEndDistance = 190
        ambientNode.light?.color = color(sky.ambient)
        ambientNode.light?.intensity = CGFloat(sky.ambientIntensity)
        sunNode.light?.color = color(sky.sun)
        sunNode.light?.intensity = CGFloat(sky.sunIntensity)
        groundMat.diffuse.contents = color(sky.ground)
    }

    func setAnimating(_ on: Bool, in view: SCNView) {
        animating = on
        view.isPlaying = on
        if !on { lock.lock(); poseAll(time: 0); lock.unlock() }
    }

    func layout(_ size: CGSize, in view: SCNView) {
        guard size.width > 1, size.height > 1, size != lastSize else { return }
        lastSize = size
        if !userMoved {
            orbit = Office3D.Orbit(aspect: Double(size.width / size.height))
            placeCamera()
        } else {
            let fit = Office3D.Orbit(aspect: Double(size.width / size.height)).fit
            orbit.fit = fit
            orbit.clamp()
            placeCamera()
        }
    }

    private func placeCamera() {
        let p = orbit.position
        cameraNode.position = SCNVector3(Float(p.x), Float(p.y), Float(p.z))
    }

    // MARK: gestures

    @objc func pan(_ g: UIPanGestureRecognizer) {
        guard let v = g.view else { return }
        let t = g.translation(in: v)
        g.setTranslation(.zero, in: v)
        userMoved = true
        orbit.drag(dx: Double(t.x), dy: Double(t.y))
        placeCamera()
    }

    @objc func pinch(_ g: UIPinchGestureRecognizer) {
        userMoved = true
        orbit.zoom(by: Double(g.scale))
        g.scale = 1
        placeCamera()
    }

    @objc func tap(_ g: UITapGestureRecognizer) {
        guard let v = view, g.state == .ended else { return }
        let p = g.location(in: v)
        lock.lock()
        var candidates: [(x: Double, y: Double, depth: Double)?] = Array(repeating: nil, count: Office3D.desks.count)
        for person in people.values {
            let d = Office3D.desks[person.slot]
            let s = v.projectPoint(SCNVector3(Float(d.x), 0.9, Float(d.z - 0.4)))
            candidates[person.slot] = (Double(s.x), Double(s.y), Double(s.z))
        }
        lock.unlock()
        if let slot = Office3D.pick(tap: (x: Double(p.x), y: Double(p.y)), candidates: candidates, radius: 48) {
            onPick(slot)
        }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        g is UIPanGestureRecognizer && other is UIPinchGestureRecognizer
            || g is UIPinchGestureRecognizer && other is UIPanGestureRecognizer
    }

    // MARK: agents

    /// Seats each agent's character at its desk and points its monitor at what it is doing.
    func apply(desks: [OfficeDesk]) {
        lock.lock()
        defer { lock.unlock() }
        let seated = Array(desks.prefix(Office3D.desks.count))
        let ids = Set(seated.map { $0.id })
        for (id, p) in people where !ids.contains(id) {
            p.root.removeFromParentNode()
            people[id] = nil
        }
        for (i, d) in seated.enumerated() {
            if let p = people[d.id], p.slot == i {
                p.state = d.state
                updateMarker(p)
            } else {
                people[d.id]?.root.removeFromParentNode()
                let p = makePerson(d, slot: i)
                people[d.id] = p
                scene.rootNode.addChildNode(p.root)
            }
        }
        for i in 0..<Office3D.desks.count {
            screens[i] = i < seated.count ? OfficeLogic.onScreen(seated[i]) : .off
            if i < screenMats.count { screenMats[i].diffuse.contents = color(Office3D.screenHex(screens[i])) }
        }
        poseAll(time: animating ? (lastTime ?? 0) : 0)
    }

    private var lastTime: Double?

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        if firstTime == nil { firstTime = time }
        let t = time - (firstTime ?? time)
        lastTime = t
        guard animating else { return }
        lock.lock()
        poseAll(time: t)
        lock.unlock()
    }

    /// Caller holds the lock.
    private func poseAll(time: Double) {
        let still = !animating
        for p in people.values {
            let a = Office3D.angles(Office3D.pose(for: p.state), time: time, phase: p.phase,
                                    seat: Office3D.desks[p.slot].seat, still: still)
            p.body.position.y = Float(a.bodyY)
            p.torso.position.y = Float(a.torsoY)
            p.torso.eulerAngles = SCNVector3(Float(a.torsoX), 0, 0)
            p.head.eulerAngles = SCNVector3(Float(a.headX), Float(a.headY), 0)
            p.armL.eulerAngles = SCNVector3(Float(a.armLx), 0, Float(a.armLz))
            p.armR.eulerAngles = SCNVector3(Float(a.armRx), 0, Float(a.armRz))
            p.legL.eulerAngles = SCNVector3(Float(a.legLx), 0, Float(a.legLz))
            p.legR.eulerAngles = SCNVector3(Float(a.legRx), 0, Float(a.legRz))
            p.marker?.position.y = Float(2.15 + (still ? 0 : sin(time * 3) * 0.05))
        }
        for (i, s) in screens.enumerated() where i < screenMats.count {
            screenMats[i].transparency = CGFloat(Office3D.screenGlow(s, time: time, still: still))
        }
    }

    private func updateMarker(_ p: OfficePerson) {
        p.marker?.removeFromParentNode()
        p.marker = nil
        guard let hex = Office3D.markerHex(p.state) else { return }
        let s = SCNSphere(radius: 0.1)
        s.segmentCount = 12
        s.firstMaterial = constant(hex)
        let n = SCNNode(geometry: s)
        n.position = SCNVector3(0, 2.15, 0)
        p.root.addChildNode(n)
        p.marker = n
    }

    // MARK: building

    private let groundMat = SCNMaterial()

    private func color(_ hex: String) -> UIColor {
        let v = OfficeArt.hex(hex)
        return UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    private func mat(_ hex: String, alpha: CGFloat = 1) -> SCNMaterial {
        let key = "\(hex)|\(alpha)"
        if let m = mats[key] { return m }
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = color(hex).withAlphaComponent(alpha)
        if alpha < 1 { m.isDoubleSided = true; m.writesToDepthBuffer = false }
        mats[key] = m
        return m
    }

    private func constant(_ hex: String) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color(hex)
        return m
    }

    /// A box whose bottom is at y, like build.ts's Batch.box.
    @discardableResult
    private func box(_ parent: SCNNode, _ hex: String, _ w: Double, _ h: Double, _ d: Double,
                     _ x: Double, _ y: Double, _ z: Double, rot: Double = 0, alpha: CGFloat = 1) -> SCNNode {
        let g = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(d), chamferRadius: 0)
        g.firstMaterial = mat(hex, alpha: alpha)
        let n = SCNNode(geometry: g)
        n.position = SCNVector3(Float(x), Float(y + h / 2), Float(z))
        n.eulerAngles.y = Float(rot)
        parent.addChildNode(n)
        return n
    }

    private func cyl(_ parent: SCNNode, _ hex: String, _ r: Double, _ h: Double, _ seg: Int, _ x: Double, _ y: Double, _ z: Double) {
        let g = SCNCylinder(radius: CGFloat(r), height: CGFloat(h))
        g.radialSegmentCount = seg
        g.firstMaterial = mat(hex)
        let n = SCNNode(geometry: g)
        n.position = SCNVector3(Float(x), Float(y + h / 2), Float(z))
        parent.addChildNode(n)
    }

    private func buildBuilding() {
        let s = staticRoot
        groundMat.lightingModel = .lambert
        let gp = SCNPlane(width: 220, height: 220)
        gp.firstMaterial = groundMat
        let gn = SCNNode(geometry: gp)
        gn.eulerAngles.x = -.pi / 2
        gn.position.y = -0.06
        scene.rootNode.addChildNode(gn)

        for r in Office3D.rooms {
            box(s, Office3D.floorHex(r.floor), r.x1 - r.x0, 0.04, r.z1 - r.z0, (r.x0 + r.x1) / 2, -0.04, (r.z0 + r.z1) / 2)
        }
        for w in Office3D.walls {
            for p in Office3D.pieces(of: w) {
                let t = Office3D.wallThickness
                let hex = w.glass ? "#a9cbe6" : (w.outer ? "#5d4636" : "#e7ddcc")
                box(s, hex, p.alongX ? p.length : t, p.h, p.alongX ? t : p.length, p.cx, 0, p.cz, alpha: w.glass ? 0.4 : 1)
                box(s, "#2a211b", p.alongX ? p.length + 0.01 : t + 0.01, 0.03, p.alongX ? t + 0.01 : p.length + 0.01,
                    p.cx, p.h, p.cz)
            }
        }
        // the boardroom table
        let bt = Office3D.boardTable
        box(s, "#6b4a33", bt.w, 0.08, bt.d, bt.x, 0.72, bt.z)
        for (dx, dz) in [(-0.8, -2.5), (0.8, -2.5), (-0.8, 2.5), (0.8, 2.5)] {
            box(s, "#30323a", 0.06, 0.72, 0.06, bt.x + dx, 0, bt.z + dz)
        }
        for d in Office3D.desks { buildDesk(s, d) }

        scene.rootNode.addChildNode(s.flattenedClone())
        s.removeFromParentNode()
    }

    /// build.ts deskAt: top, legs, divider, monitor, keyboard, mug, chair. The screens stay separate.
    private func buildDesk(_ s: SCNNode, _ d: Office3D.DeskSpot) {
        let x = d.deskX, z = d.deskZ, rot = d.deskRot
        let fx = sin(rot), fz = cos(rot)
        func along(_ a: Double, _ b: Double) -> (x: Double, z: Double) { Office3D.along(x: x, z: z, rot: rot, a: a, b: b) }
        box(s, "#d8c3a0", 1.5, 0.05, 0.78, x, 0.72, z, rot: rot)
        for (a, b) in [(-0.68, -0.33), (0.68, -0.33), (-0.68, 0.33), (0.68, 0.33)] {
            let p = along(a, b)
            box(s, "#30323a", 0.05, 0.72, 0.05, p.x, 0, p.z, rot: rot)
        }
        if d.open {
            let p = along(0, -0.42)
            box(s, "#3f6266", 1.5, 0.5, 0.05, p.x, 0.74, p.z, rot: rot)
        }
        let m = along(0, -0.2)
        box(s, "#30323a", 0.06, 0.2, 0.06, m.x, 0.77, m.z, rot: rot)
        box(s, "#30323a", 0.22, 0.02, 0.16, m.x, 0.77, m.z, rot: rot)
        box(s, "#1b1d22", 0.66, 0.42, 0.04, m.x, 0.95, m.z, rot: rot)
        let plane = SCNPlane(width: 0.6, height: 0.36)
        let sm = SCNMaterial()
        sm.lightingModel = .constant
        sm.diffuse.contents = color(Office3D.screenHex(.off))
        plane.firstMaterial = sm
        let sn = SCNNode(geometry: plane)
        sn.position = SCNVector3(Float(m.x + fx * 0.022), 1.16, Float(m.z + fz * 0.022))
        sn.eulerAngles.y = Float(rot)
        scene.rootNode.addChildNode(sn)
        screenMats.append(sm)
        let k = along(0, 0.12)
        box(s, "#d9dbe0", 0.44, 0.02, 0.14, k.x, 0.77, k.z, rot: rot)
        let c = along(0.5, 0.05)
        cyl(s, "#f4f1ea", 0.04, 0.09, 8, c.x, 0.77, c.z)
        // chair: build.ts chair(), the person sits on the +z side of a desk with rot 0
        let h = along(0, 0.78)
        let bx = sin(rot), bz = cos(rot)
        cyl(s, "#30323a", 0.04, 0.42, 6, h.x, 0, h.z)
        cyl(s, "#30323a", 0.26, 0.04, 5, h.x, 0, h.z)
        box(s, "#262a33", 0.5, 0.08, 0.48, h.x, 0.42, h.z, rot: rot)
        box(s, "#262a33", 0.48, 0.55, 0.07, h.x + bx * 0.24, 0.5, h.z + bz * 0.24, rot: rot)
    }

    // MARK: people

    private func makePerson(_ d: OfficeDesk, slot: Int) -> OfficePerson {
        let spot = Office3D.desks[slot]
        let look = Office3D.lookFor(d.agent.id)
        let p = OfficePerson(id: d.id, slot: slot, state: d.state,
                             phase: Double(Office3D.hash(d.agent.id) % 1000) / 1000 * 6.28)
        p.root.position = SCNVector3(Float(spot.x), 0, Float(spot.z))
        p.root.eulerAngles.y = Float(spot.face + Double.pi)
        p.root.addChildNode(p.body)
        p.hips.position.y = Float(Office3D.hip)
        p.body.addChildNode(p.hips)

        func part(_ parent: SCNNode, _ hex: String, _ w: Double, _ h: Double, _ dd: Double, _ x: Double, _ y: Double, _ z: Double) {
            let g = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(dd), chamferRadius: 0)
            g.firstMaterial = mat(hex)
            let n = SCNNode(geometry: g)
            n.position = SCNVector3(Float(x), Float(y), Float(z))
            parent.addChildNode(n)
        }
        for (leg, x) in [(p.legL, -0.11), (p.legR, 0.11)] {
            leg.position = SCNVector3(Float(x), 0, 0)
            part(leg, look.pants, 0.17, 0.72, 0.19, 0, -0.36, 0)
            part(leg, "#1c1c22", 0.18, 0.08, 0.27, 0, -0.74, 0.04)
            p.hips.addChildNode(leg)
        }
        p.hips.addChildNode(p.torso)
        part(p.torso, look.shirt, 0.46, 0.54, 0.27, 0, 0.27, 0)
        for (arm, x) in [(p.armL, -0.3), (p.armR, 0.3)] {
            arm.position = SCNVector3(Float(x), 0.5, 0)
            part(arm, look.shirt, 0.13, 0.5, 0.15, 0, -0.23, 0)
            part(arm, look.skin, 0.12, 0.11, 0.13, 0, -0.52, 0)
            p.torso.addChildNode(arm)
        }
        p.head.position = SCNVector3(0, 0.56, 0)
        p.torso.addChildNode(p.head)
        let h = p.head
        part(h, look.skin, 0.1, 0.07, 0.1, 0, 0.02, 0)
        part(h, look.skin, 0.33, 0.34, 0.31, 0, 0.22, 0)
        part(h, "#15141a", 0.05, 0.06, 0.02, -0.075, 0.23, 0.16)
        part(h, "#15141a", 0.05, 0.06, 0.02, 0.075, 0.23, 0.16)
        part(h, look.hair, 0.35, 0.09, 0.33, 0, 0.41, -0.005)
        switch look.style {
        case 1:
            part(h, look.hair, 0.35, 0.42, 0.08, 0, 0.2, -0.15)
            part(h, look.hair, 0.05, 0.3, 0.26, -0.17, 0.25, -0.02)
            part(h, look.hair, 0.05, 0.3, 0.26, 0.17, 0.25, -0.02)
        case 2:
            part(h, look.hair, 0.16, 0.14, 0.16, 0, 0.5, -0.08)
            part(h, look.hair, 0.35, 0.2, 0.06, 0, 0.31, -0.15)
        case 3:
            part(h, look.hair, 0.35, 0.08, 0.06, 0, 0.36, 0.14)
            part(h, look.hair, 0.35, 0.22, 0.06, 0, 0.3, -0.15)
        default:
            part(h, look.hair, 0.35, 0.2, 0.06, 0, 0.32, -0.15)
        }
        updateMarker(p)
        return p
    }
}
