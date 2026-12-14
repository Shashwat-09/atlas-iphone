import SwiftUI
import SceneKit
import UIKit
import AtlasKit

/// The 3D Brain: the laptop's three.js brain drawn natively with SceneKit. One shared ball and one shared glow per
/// kind of memory (no pictures), thin link lines, a faint cloud of neurons (Brain) or dust (Galaxy), a slow turn by
/// itself, drag to turn and pinch to zoom. The maths for where things sit is AtlasKit's BrainLayout3D.
struct BrainSceneView: UIViewRepresentable {
    let graph: BrainMapGraph
    let positions: [String: BrainV3]
    let look: BrainMapLook
    let selected: String?
    let matches: Set<String>?
    /// Not on screen (or the app is in the background): nothing is drawn.
    let paused: Bool
    let reduceMotion: Bool
    /// Changes when the owner taps Reset: the camera goes back to where it started.
    let resetToken: Int
    let onSelect: (String?) -> Void

    func makeCoordinator() -> BrainSceneCoordinator { BrainSceneCoordinator() }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero)
        context.coordinator.attach(to: v)
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let c = context.coordinator
        c.onSelect = onSelect
        c.update(graph: graph, positions: positions, look: look, selected: selected, matches: matches,
                 paused: paused, reduceMotion: reduceMotion, resetToken: resetToken)
    }

    static func dismantleUIView(_ v: SCNView, coordinator: BrainSceneCoordinator) {
        v.isPlaying = false
        v.scene?.isPaused = true
        v.delegate = nil
        v.scene = nil
    }
}

final class BrainSceneCoordinator: NSObject, SCNSceneRendererDelegate, UIGestureRecognizerDelegate {
    var onSelect: (String?) -> Void = { _ in }

    private let scene = SCNScene()
    private let world = SCNNode()      // everything that turns by itself
    private let yaw = SCNNode()        // camera rig: around
    private let pitch = SCNNode()      // camera rig: up and down
    private let cameraNode = SCNNode()
    private let dotsNode = SCNNode()
    private var edgesNode: SCNNode?
    private var selEdgesNode: SCNNode?
    private var tissueNode: SCNNode?
    private var dustNode: SCNNode?
    private let ring = SCNNode()
    private var dots: [String: SCNNode] = [:]
    private var sizes: [String: Double] = [:]
    private var ballGeo: [String: SCNGeometry] = [:]
    private var glowGeo: [String: SCNGeometry] = [:]

    private var graph = BrainMapGraph.empty
    private var positions: [String: BrainV3] = [:]
    private var look: BrainMapLook?
    private var selected: String?
    private var matches: Set<String>?
    private var resetToken = 0
    private var reduceMotion = false
    private var paused = false

    private var phi = 1.0
    private var theta = 0.0
    private var dist = 4.0
    private var pinchStart = 4.0
    private var lastInput: TimeInterval = 0
    private var lastTick: TimeInterval = 0
    private var spinning = true
    private weak var view: SCNView?

    /// After the owner drags or zooms, it waits this long before turning by itself again.
    private static let restAfterInput: TimeInterval = 4

    // MARK: Setup

    func attach(to v: SCNView) {
        view = v
        v.scene = scene
        v.backgroundColor = .black
        v.antialiasingMode = .multisampling2X
        v.preferredFramesPerSecond = 30
        v.autoenablesDefaultLighting = false
        v.allowsCameraControl = false
        v.isPlaying = true
        v.delegate = self
        v.isAccessibilityElement = true
        v.accessibilityLabel = "Your memories as a 3D brain. Drag to turn it, pinch to zoom, tap a memory to read it."

        let cam = SCNCamera()
        cam.fieldOfView = 40
        cam.zNear = 0.05
        cam.zFar = 80
        cameraNode.camera = cam
        pitch.addChildNode(cameraNode)
        yaw.addChildNode(pitch)
        scene.rootNode.addChildNode(yaw)
        scene.rootNode.addChildNode(world)
        world.addChildNode(dotsNode)

        // The selection ring, moved onto whichever memory is open.
        let plane = SCNPlane(width: 1, height: 1)
        let m = Self.glowMaterial(colour: .white, shader: Self.ringShader)
        plane.materials = [m]
        ring.geometry = plane
        ring.constraints = [SCNBillboardConstraint()]
        ring.scale = SCNVector3(3.4, 3.4, 3.4)
        ring.renderingOrder = 10
        ring.isHidden = true

        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        pan.maximumNumberOfTouches = 2
        pan.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
        pinch.delegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        v.addGestureRecognizer(pan)
        v.addGestureRecognizer(pinch)
        v.addGestureRecognizer(tap)

        buildBackdrops()
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        return true
    }

    // MARK: Updating from SwiftUI

    func update(graph: BrainMapGraph, positions: [String: BrainV3], look: BrainMapLook, selected: String?,
                matches: Set<String>?, paused: Bool, reduceMotion: Bool, resetToken: Int) {
        let graphChanged = graph != self.graph
        let lookChanged = look != self.look
        let first = self.look == nil
        if graphChanged {
            self.graph = graph
            buildDots()
        }
        if lookChanged {
            self.look = look
            applyLook(animated: !first)
        }
        if graphChanged || lookChanged || positions != self.positions {
            self.positions = positions
            placeDots(animated: !graphChanged && !first)
            buildEdges(fade: !graphChanged && !first)
        }
        if graphChanged || selected != self.selected || matches != self.matches {
            self.selected = selected
            self.matches = matches
            applyState()
            buildSelectedEdges()
        }
        if resetToken != self.resetToken {
            self.resetToken = resetToken
            resetCamera()
        }
        self.reduceMotion = reduceMotion
        self.paused = paused
        applyPlaying()
    }

    /// Hidden: stop drawing. Reduce Motion: no turning by itself; the picture only redraws when it is touched.
    private func applyPlaying() {
        guard let v = view else { return }
        scene.isPaused = paused
        v.isPlaying = !paused && !reduceMotion
        spinning = !paused && !reduceMotion
    }

    // MARK: Building the scene

    private static func colour(_ kind: String) -> UIColor {
        let c = BrainLayout3D.rgb(BrainMap.kindColours[kind] ?? "#c7c7cc")
        return UIColor(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: 1)
    }

    /// A soft round glow: bright in the middle, fading to nothing at the edge. Added to what is behind it.
    private static let glowShader = """
    float2 uv = _surface.diffuseTexcoord;
    float d = length(uv - float2(0.5, 0.5)) * 2.0;
    float a = exp(-d * d * 4.5) * (1.0 - smoothstep(0.8, 1.0, d));
    _output.color = float4(_output.color.rgb * a, a);
    """

    private static let ringShader = """
    float2 uv = _surface.diffuseTexcoord;
    float d = length(uv - float2(0.5, 0.5)) * 2.0;
    float a = 1.0 - smoothstep(0.0, 0.07, abs(d - 0.5));
    _output.color = float4(_output.color.rgb * a, a);
    """

    private static func glowMaterial(colour: UIColor, shader: String) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = colour
        m.isDoubleSided = true
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.shaderModifiers = [.fragment: shader]
        return m
    }

    private func geometries(for kind: String) -> (SCNGeometry, SCNGeometry) {
        if let b = ballGeo[kind], let g = glowGeo[kind] { return (b, g) }
        let ball = SCNSphere(radius: 1)
        ball.segmentCount = 14
        let bm = SCNMaterial()
        bm.lightingModel = .constant
        bm.diffuse.contents = Self.colour(kind)
        ball.materials = [bm]
        let plane = SCNPlane(width: 1, height: 1)
        plane.materials = [Self.glowMaterial(colour: Self.colour(kind), shader: Self.glowShader)]
        ballGeo[kind] = ball
        glowGeo[kind] = plane
        return (ball, plane)
    }

    private func buildDots() {
        for n in dotsNode.childNodes { n.removeFromParentNode() }
        ring.removeFromParentNode()
        dots = [:]
        sizes = [:]
        for n in graph.nodes {
            let (ball, glow) = geometries(for: n.kind)
            let size = BrainLayout3D.nodeSize(kind: n.kind, weight: n.weight)
            let node = SCNNode(geometry: ball)
            node.name = "n:" + n.id
            node.scale = SCNVector3(Float(size), Float(size), Float(size))
            let halo = SCNNode(geometry: glow)
            halo.name = "halo"
            halo.scale = SCNVector3(5.2, 5.2, 5.2)
            halo.opacity = 0.55
            halo.constraints = [SCNBillboardConstraint()]
            node.addChildNode(halo)
            dotsNode.addChildNode(node)
            dots[n.id] = node
            sizes[n.id] = size
        }
    }

    private func placeDots(animated: Bool) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.9 : 0
        for (id, node) in dots {
            if let p = positions[id] { node.position = SCNVector3(Float(p.x), Float(p.y), Float(p.z)) }
        }
        SCNTransaction.commit()
    }

    private func lineNode(_ pairs: [(BrainV3, BrainV3)], alpha: CGFloat) -> SCNNode? {
        if pairs.isEmpty { return nil }
        var verts: [SCNVector3] = []
        verts.reserveCapacity(pairs.count * 2)
        for (a, b) in pairs {
            verts.append(SCNVector3(Float(a.x), Float(a.y), Float(a.z)))
            verts.append(SCNVector3(Float(b.x), Float(b.y), Float(b.z)))
        }
        let idx = (0..<Int32(verts.count)).map { $0 }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts)],
                              elements: [SCNGeometryElement(indices: idx, primitiveType: .line)])
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white.withAlphaComponent(alpha)
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        geo.materials = [m]
        return SCNNode(geometry: geo)
    }

    private func buildEdges(fade: Bool) {
        edgesNode?.removeFromParentNode()
        let pairs: [(BrainV3, BrainV3)] = graph.edges.compactMap { e in
            guard let a = positions[e.a], let b = positions[e.b] else { return nil }
            return (a, b)
        }
        edgesNode = lineNode(pairs, alpha: 0.16)
        if let n = edgesNode {
            n.renderingOrder = -2
            if fade {
                n.opacity = 0
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.9
                n.opacity = 1
                SCNTransaction.commit()
            }
            world.addChildNode(n)
        }
    }

    /// The links of the open memory, drawn brighter.
    private func buildSelectedEdges() {
        selEdgesNode?.removeFromParentNode()
        selEdgesNode = nil
        guard let s = selected else { return }
        let pairs: [(BrainV3, BrainV3)] = graph.edges.compactMap { e in
            guard e.a == s || e.b == s, let a = positions[e.a], let b = positions[e.b] else { return nil }
            return (a, b)
        }
        selEdgesNode = lineNode(pairs, alpha: 0.85)
        if let n = selEdgesNode {
            n.renderingOrder = -1
            world.addChildNode(n)
        }
    }

    /// Search lights up its matches and dims the rest; the open memory is bigger with a ring round it.
    private func applyState() {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.25
        for (id, node) in dots {
            let lit = matches?.contains(id) ?? false
            let dim = matches != nil && !lit
            let size = Float(sizes[id] ?? 0.05)
            let k: Float = id == selected ? 1.5 : (lit ? 1.25 : 1)
            node.scale = SCNVector3(size * k, size * k, size * k)
            node.opacity = dim ? 0.12 : 1
            node.childNode(withName: "halo", recursively: false)?.opacity = (lit || id == selected) ? 1 : 0.55
        }
        SCNTransaction.commit()
        ring.removeFromParentNode()
        if let s = selected, let node = dots[s] {
            node.addChildNode(ring)
            ring.isHidden = false
        }
    }

    // MARK: Backdrops (the neurons and the dust)

    private func cloudNode(_ cloud: BrainCloud, pointSize: CGFloat) -> SCNNode? {
        let n = cloud.points.count
        if n == 0 { return nil }
        let verts = cloud.points.map { SCNVector3(Float($0.x), Float($0.y), Float($0.z)) }
        var cols: [Float] = []
        cols.reserveCapacity(n * 4)
        for c in cloud.colours { cols.append(contentsOf: [c.r, c.g, c.b, 1]) }
        let colourSource = SCNGeometrySource(data: cols.withUnsafeBufferPointer { Data(buffer: $0) },
                                             semantic: .color, vectorCount: n, usesFloatComponents: true,
                                             componentsPerVector: 4, bytesPerComponent: MemoryLayout<Float>.size,
                                             dataOffset: 0, dataStride: MemoryLayout<Float>.size * 4)
        let element = SCNGeometryElement(indices: (0..<Int32(n)).map { $0 }, primitiveType: .point)
        element.pointSize = pointSize
        element.minimumPointScreenSpaceRadius = 0.6
        element.maximumPointScreenSpaceRadius = pointSize * 1.6
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), colourSource], elements: [element])
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.readsFromDepthBuffer = false
        geo.materials = [m]
        let node = SCNNode(geometry: geo)
        node.renderingOrder = -3
        return node
    }

    private func buildBackdrops() {
        tissueNode = cloudNode(BrainLayout3D.brainTissue(count: 2600), pointSize: 0.02)
        dustNode = cloudNode(BrainLayout3D.galaxyDust(count: 2400), pointSize: 0.03)
        if let t = tissueNode { world.addChildNode(t) }
        if let d = dustNode { world.addChildNode(d) }
        tissueNode?.opacity = 0
        dustNode?.opacity = 0
    }

    // MARK: The camera

    private func applyCamera() {
        yaw.eulerAngles.y = Float(theta)
        pitch.eulerAngles.x = Float(-(Double.pi / 2 - phi))
        cameraNode.position = SCNVector3(0, 0, Float(dist))
    }

    private func applyLook(animated: Bool) {
        guard let look = look else { return }
        let c = BrainLayout3D.camera(for: look)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.9 : 0
        phi = c.phi
        dist = c.dist
        if !animated { theta = c.theta }
        applyCamera()
        tissueNode?.opacity = look == .brain ? 1 : 0
        dustNode?.opacity = look == .galaxy ? 1 : 0
        SCNTransaction.commit()
    }

    private func resetCamera() {
        guard let look = look else { return }
        let c = BrainLayout3D.camera(for: look)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.5
        phi = c.phi
        dist = c.dist
        applyCamera()
        SCNTransaction.commit()
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let dt = lastTick == 0 ? 0 : min(0.1, time - lastTick)
        lastTick = time
        guard spinning, let look = look, time - lastInput > Self.restAfterInput, selected == nil else { return }
        world.eulerAngles.y += Float(BrainLayout3D.camera(for: look).spin * dt)
    }

    // MARK: Touch

    private func touched() {
        lastInput = CACurrentMediaTime()
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: g.view)
        g.setTranslation(.zero, in: g.view)
        theta -= Double(t.x) * 0.007
        phi = BrainLayout3D.clampPhi(phi - Double(t.y) * 0.007)
        touched()
        applyCamera()
    }

    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        guard let look = look else { return }
        if g.state == .began { pinchStart = dist }
        guard g.scale > 0 else { return }
        dist = BrainLayout3D.clampDist(pinchStart / Double(g.scale), look: look)
        touched()
        applyCamera()
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        guard let v = view else { return }
        let hits = v.hitTest(g.location(in: v), options: [
            SCNHitTestOption.boundingBoxOnly: true,
            SCNHitTestOption.searchMode: SCNHitTestSearchMode.all.rawValue,
        ])
        for h in hits {
            var n: SCNNode? = h.node
            while let cur = n {
                if let name = cur.name, name.hasPrefix("n:") {
                    onSelect(String(name.dropFirst(2)))
                    return
                }
                n = cur.parent
            }
        }
        onSelect(nil)
    }
}
