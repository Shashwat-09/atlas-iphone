import SwiftUI
import SceneKit
import UIKit
import AtlasKit

/// The 3D Office, drawn natively with SceneKit (no web view, no texture files): the whole CODIFY LABS building of the
/// desktop app's three.js office (apps/island/src/office/three) ported, with every room, its furniture, the windows,
/// the boardroom with its screen and Atlas the host. Each agent is a character who walks to where it belongs: the desk
/// while working, the boardroom when it needs you, the lounge, coffee bar or game room when free, out of the door when
/// done. The numbers (plan, spots, walking, poses, camera) live in AtlasKit; the building is made in Office3DBuilder.
///
/// Camera: opens like the desktop's Overview, fitted to this view's shape. Pinch to zoom. To turn it, drag with two
/// fingers in the small view (one finger scrolls the page) and with one finger in full screen. Tap a character to open
/// that agent. Drawing stops when the screen is not showing; under Reduce Motion people are simply at their place.
struct Office3DView: UIViewRepresentable {
    let desks: [OfficeDesk]
    let dark: Bool
    /// False when hidden or inactive: no drawing on a timer.
    let animate: Bool
    let reduceMotion: Bool
    /// Edge to edge: one finger turns the room.
    let fullscreen: Bool
    let boardBig: String
    let boardSmall: String
    let onPick: (String) -> Void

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
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Office3DCoordinator.pinch(_:)))
        let tap = UITapGestureRecognizer(target: c, action: #selector(Office3DCoordinator.tap(_:)))
        for g in [pan, pinch, tap] as [UIGestureRecognizer] {
            g.delegate = c
            view.addGestureRecognizer(g)
        }
        c.panGesture = pan
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.onPick = onPick
        c.setMode(fullscreen: fullscreen, view: view)
        c.setSky(dark: dark)
        c.setAnimating(animate && !reduceMotion, in: view)
        c.apply(desks: desks, reduced: reduceMotion, big: boardBig, small: boardSmall)
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Office3DCoordinator) {
        (view as? OfficeSCNView)?.unlockScroll()
        view.isPlaying = false
        view.delegate = nil
        view.scene = nil
    }
}

final class OfficeSCNView: SCNView {
    var onLayout: ((CGSize) -> Void)?
    /// In the small view a second finger takes the page's scrolling away for as long as it is down, so two fingers turn
    /// the room instead of also scrolling the page.
    var locksScroll = false
    private weak var locked: UIScrollView?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?(bounds.size)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if locksScroll, activeTouches(event, fallback: touches) >= 2 { lockScroll() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        if activeTouches(event, fallback: []) < 2 { unlockScroll() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        if activeTouches(event, fallback: []) < 2 { unlockScroll() }
    }

    private func activeTouches(_ event: UIEvent?, fallback: Set<UITouch>) -> Int {
        let all = event?.touches(for: self) ?? fallback
        return all.filter { $0.phase != .ended && $0.phase != .cancelled }.count
    }

    private func lockScroll() {
        guard locked == nil else { return }
        var v: UIView? = superview
        while let x = v {
            if let sv = x as? UIScrollView, sv.isScrollEnabled {
                sv.isScrollEnabled = false
                locked = sv
                return
            }
            v = x.superview
        }
    }

    func unlockScroll() {
        locked?.isScrollEnabled = true
        locked = nil
    }
}

/// The nodes of one character.
private final class PersonNodes {
    let root = SCNNode()
    let body = SCNNode()
    let hips = SCNNode()
    let torso = SCNNode()
    let head = SCNNode()
    let legL = SCNNode(), legR = SCNNode(), armL = SCNNode(), armR = SCNNode()
    var marker: SCNNode?
    var markerHex: String?
    var ring: SCNNode?
}

final class Office3DCoordinator: NSObject, SCNSceneRendererDelegate, UIGestureRecognizerDelegate {
    var onPick: (String) -> Void = { _ in }
    var panGesture: UIPanGestureRecognizer?

    private weak var view: SCNView?
    private let scene = SCNScene()
    private let cameraNode = SCNNode()
    private let lookTarget = SCNNode()
    private let ambientNode = SCNNode()
    private let sunNode = SCNNode()
    private let groundMat = SCNMaterial()
    private var orbit = Office3D.Orbit(aspect: 0.5)
    private var userMoved = false
    private var lastSize = CGSize.zero
    private var dark: Bool?
    private var animating = false
    private var fullscreen: Bool?
    private var reduced = false

    private let lock = NSLock()
    private let builder = OfficeBuilder()
    private var built: OfficeBuilt?
    private let crowd = OfficeCrowd()
    private var nodes: [String: PersonNodes] = [:]
    private var shownScreens: [OfficeScreen?] = Array(repeating: nil, count: Office3D.desks.count)
    private var firstTime: TimeInterval?
    private var lastT = 0.0
    private var boxes: [String: SCNBox] = [:]

    // MARK: setup

    func attach(_ view: SCNView) {
        self.view = view
        view.scene = scene
        scene.rootNode.addChildNode(cameraNode)
        let cam = SCNCamera()
        cam.fieldOfView = CGFloat(Office3D.Orbit.fov)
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

        groundMat.lightingModel = .lambert
        let gp = SCNPlane(width: 220, height: 220)
        gp.firstMaterial = groundMat
        let gn = SCNNode(geometry: gp)
        gn.eulerAngles.x = -.pi / 2
        gn.position.y = -0.14
        scene.rootNode.addChildNode(gn)

        let b = builder.build()
        scene.rootNode.addChildNode(b.staticRoot)
        scene.rootNode.addChildNode(b.leafRoot)
        scene.rootNode.addChildNode(b.dynamicRoot)
        built = b
        placeCamera()
    }

    func setMode(fullscreen full: Bool, view: SCNView) {
        guard fullscreen != full else { return }
        fullscreen = full
        let n = full ? 1 : 2
        panGesture?.minimumNumberOfTouches = n
        panGesture?.maximumNumberOfTouches = n
        (view as? OfficeSCNView)?.locksScroll = !full
        if full { (view as? OfficeSCNView)?.unlockScroll() }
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
        guard let b = built else { return }
        b.windowMat.diffuse.contents = color(Office3D.windowHex(dark: dark))
        for g in b.glowMats { g.diffuse.intensity = dark ? 1 : 0.55 }
        for n in b.night { n.isHidden = !dark }
        let leaf = color(Office3D.foliageHex(dark: dark))
        b.leafRoot.enumerateHierarchy { node, _ in
            node.geometry?.materials.forEach { $0.diffuse.contents = leaf }
        }
        lock.lock()
        syncScreens(time: lastT)
        lock.unlock()
    }

    func setAnimating(_ on: Bool, in view: SCNView) {
        animating = on
        view.isPlaying = on
        if !on {
            lock.lock()
            sync(time: 0)
            lock.unlock()
        }
    }

    func layout(_ size: CGSize, in view: SCNView) {
        guard size.width > 1, size.height > 1, size != lastSize else { return }
        lastSize = size
        let fresh = Office3D.Orbit(aspect: Double(size.width / size.height))
        if !userMoved {
            orbit = fresh
        } else {
            orbit.fit = fresh.fit
            orbit.clamp()
        }
        placeCamera()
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
        var ids: [String] = []
        var candidates: [(x: Double, y: Double, depth: Double)?] = []
        lock.lock()
        for id in crowd.order where id != OfficeCrowd.atlasID {
            guard let person = crowd.people[id], !person.gone, person.actor != nil else { continue }
            let s = v.projectPoint(SCNVector3(Float(person.x), 1.1, Float(person.z)))
            ids.append(id)
            candidates.append((x: Double(s.x), y: Double(s.y), depth: Double(s.z)))
            if let spot = person.spot, spot.key.hasPrefix("desk"), person.arrived {
                // the desk's monitor counts too
                let m = v.projectPoint(SCNVector3(Float(person.x), 1.1, Float(person.z - 0.9)))
                ids.append(id)
                candidates.append((x: Double(m.x), y: Double(m.y), depth: Double(m.z)))
            }
        }
        lock.unlock()
        if let i = Office3D.pick(tap: (x: Double(p.x), y: Double(p.y)), candidates: candidates, radius: 44) {
            onPick(ids[i])
        }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        g is UIPanGestureRecognizer && other is UIPinchGestureRecognizer
            || g is UIPinchGestureRecognizer && other is UIPanGestureRecognizer
    }

    // MARK: agents

    /// Tells the crowd who is on the floor and what the boardroom screen says.
    func apply(desks: [OfficeDesk], reduced: Bool, big: String, small: String) {
        if let b = built {
            OfficeBuilder.setText(b.boardBig, big, size: 0.4, maxW: 2.8)
            OfficeBuilder.setText(b.boardSmall, small, size: 0.24, maxW: 2.8)
        }
        lock.lock()
        defer { lock.unlock() }
        self.reduced = reduced
        crowd.setCast(desks.map { OfficeActor(desk: $0) }, reduced: reduced)
        if !animating { crowd.step(dt: 0, still: true) }
        sync(time: animating ? lastT : 0)
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        if firstTime == nil { firstTime = time }
        let t = time - (firstTime ?? time)
        let dt = min(0.1, max(0, t - lastT))
        lastT = t
        guard animating else { return }
        lock.lock()
        crowd.step(dt: dt, still: reduced)
        sync(time: t)
        lock.unlock()
    }

    // MARK: drawing the crowd (caller holds the lock)

    private func sync(time: Double) {
        for id in Array(nodes.keys) where crowd.people[id] == nil {
            nodes[id]?.root.removeFromParentNode()
            nodes[id] = nil
        }
        let still = !animating
        for id in crowd.order {
            guard let p = crowd.people[id] else { continue }
            let n: PersonNodes
            if let existing = nodes[id] { n = existing } else {
                n = makePerson(id: id, scale: p.scale)
                scene.rootNode.addChildNode(n.root)
                nodes[id] = n
            }
            n.root.isHidden = p.gone
            if p.gone { continue }
            let pz = crowd.pose(of: p)
            let a = Office3D.angles(pz, time: time, phase: p.phase, seat: p.spot?.seat ?? 0.5, still: still && pz != .walk)
            n.root.position = SCNVector3(Float(p.x), 0, Float(p.z))
            n.root.eulerAngles.y = Float(p.rot)
            n.body.position.y = Float(a.bodyY)
            n.torso.position.y = Float(a.torsoY)
            n.torso.eulerAngles = SCNVector3(Float(a.torsoX), 0, 0)
            n.head.eulerAngles = SCNVector3(Float(a.headX), Float(a.headY), 0)
            n.armL.eulerAngles = SCNVector3(Float(a.armLx), 0, Float(a.armLz))
            n.armR.eulerAngles = SCNVector3(Float(a.armRx), 0, Float(a.armRz))
            n.legL.eulerAngles = SCNVector3(Float(a.legLx), 0, Float(a.legLz))
            n.legR.eulerAngles = SCNVector3(Float(a.legRx), 0, Float(a.legRz))
            n.ring?.position.y = Float(0.66 + (still ? 0 : sin(time * 2) * 0.03))
            let hex = p.actor.flatMap { Office3D.markerHex($0.state) }
            if hex != n.markerHex { setMarker(n, hex) }
            n.marker?.position.y = Float(2.15 + (still ? 0 : sin(time * 3) * 0.05))
        }
        syncScreens(time: time)
    }

    private func syncScreens(time: Double) {
        guard let b = built else { return }
        let still = !animating
        let night = dark == true
        for i in 0..<min(b.monitors.count, crowd.screens.count) {
            let s = crowd.screens[i]
            if shownScreens[i] != s {
                shownScreens[i] = s
                b.monitors[i].diffuse.contents = color(Office3D.screenHex(s))
                if i < b.deskGlowMats.count { b.deskGlowMats[i].diffuse.contents = color(Office3D.screenHex(s)) }
            }
            b.monitors[i].transparency = CGFloat(Office3D.screenGlow(s, time: time, still: still))
            if i < b.deskGlow.count { b.deskGlow[i].isHidden = !(night && crowd.lit[i]) }
        }
    }

    private func setMarker(_ n: PersonNodes, _ hex: String?) {
        n.marker?.removeFromParentNode()
        n.marker = nil
        n.markerHex = hex
        guard let hex else { return }
        let s = SCNSphere(radius: 0.1)
        s.segmentCount = 12
        s.firstMaterial = builder.constantMat(hex)
        let m = SCNNode(geometry: s)
        m.position = SCNVector3(0, 2.15, 0)
        n.root.addChildNode(m)
        n.marker = m
    }

    // MARK: people

    private func color(_ hex: String) -> UIColor { OfficeBuilder.color(hex) }

    private func part(_ parent: SCNNode, _ hex: String, _ w: Double, _ h: Double, _ d: Double, _ x: Double, _ y: Double, _ z: Double) {
        let key = "\(w)|\(h)|\(d)|\(hex)"
        let g: SCNBox
        if let c = boxes[key] { g = c } else {
            g = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(d), chamferRadius: 0)
            g.firstMaterial = builder.mat(hex)
            boxes[key] = g
        }
        let n = SCNNode(geometry: g)
        n.position = SCNVector3(Float(x), Float(y), Float(z))
        parent.addChildNode(n)
    }

    /// people.ts makeBody(): boxes only.
    private func makePerson(id: String, scale: Double) -> PersonNodes {
        let atlas = id == OfficeCrowd.atlasID
        return buildPerson(look: atlas ? Office3D.atlasLook : Office3D.lookFor(id), atlas: atlas, scale: scale)
    }

    private func buildPerson(look: Office3D.Look, atlas: Bool, scale: Double) -> PersonNodes {
        let p = PersonNodes()
        p.root.scale = SCNVector3(Float(scale), Float(scale), Float(scale))
        p.root.addChildNode(p.body)
        p.hips.position.y = Float(Office3D.hip)
        p.body.addChildNode(p.hips)
        for (leg, x) in [(p.legL, -0.11), (p.legR, 0.11)] {
            leg.position = SCNVector3(Float(x), 0, 0)
            part(leg, look.pants, 0.17, 0.72, 0.19, 0, -0.36, 0)
            part(leg, "#1c1c22", 0.18, 0.08, 0.27, 0, -0.74, 0.04)
            p.hips.addChildNode(leg)
        }
        p.hips.addChildNode(p.torso)
        part(p.torso, look.shirt, 0.46, 0.54, 0.27, 0, 0.27, 0)
        if atlas { part(p.torso, "#e8ebff", 0.2, 0.3, 0.02, 0, 0.33, 0.14) }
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
        if atlas {
            // Atlas wears a soft ring over its head in Atlas's colour
            let t = SCNTorus(ringRadius: 0.2, pipeRadius: 0.025)
            t.ringSegmentCount = 20
            t.pipeSegmentCount = 5
            t.firstMaterial = builder.constantMat(Office3D.atlasRingHex)
            let r = SCNNode(geometry: t)
            r.position = SCNVector3(0, 0.66, 0)
            h.addChildNode(r)
            p.ring = r
        }
        return p
    }
}
