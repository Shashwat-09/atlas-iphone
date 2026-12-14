import SwiftUI
import AtlasKit
import AtlasUI

extension Color {
    /// "#rrggbb".
    init(brainHex hex: String) {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0xc7c7cc
        self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
}

/// The Brain map: the laptop's memory map drawn flat on black. Drag to move, pinch to zoom, tap a memory for its
/// sheet. Read only, the same as the web's map.
struct BrainMapView: View {
    let query: String
    let onList: () -> Void
    let onImport: () -> Void

    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look

    private enum Phase { case loading, failed, ready }

    @State private var phase: Phase = .loading
    @State private var raw: [String: Any] = [:]
    @State private var graph = BrainMapGraph.empty
    @State private var kinds: [String: String] = [:]
    @State private var now = Date().timeIntervalSince1970
    @State private var positions: [String: BrainMapPoint] = [:]
    @State private var mapLook: BrainMapLook = .brain
    @State private var selected: String?
    @State private var zoom = 1.0
    @State private var pan = CGSize.zero
    @State private var liveZoom = 1.0
    @State private var livePan = CGSize.zero
    @State private var tries = 0

    private var empty: Bool { BrainMap.isEmpty(raw, graph: graph) }
    private var matches: Set<String>? { BrainMap.matchIds(query, graph: graph) }
    private var sheet: BrainMapSheet? {
        guard let s = selected else { return nil }
        return BrainMap.sheet(for: s, graph: graph, kinds: kinds, now: now)
    }

    var body: some View {
        ZStack {
            Color.black
            if phase == .ready && !empty {
                canvas
                VStack {
                    lookPicker
                    Spacer(minLength: 0)
                }
                if let s = sheet { sheetView(s) }
            } else {
                note
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: look.radius, style: .continuous))
        .task(id: "\(tries)|\(model.online)") { await load() }
        .onChange(of: mapLook) { _, _ in positions = BrainMap.layout(graph, look: mapLook) }
    }

    // MARK: Drawing

    private var canvas: some View {
        GeometryReader { geo in
            let size = geo.size
            let z = BrainMap.clampZoom(zoom * liveZoom)
            let off = CGSize(width: pan.width + livePan.width, height: pan.height + livePan.height)
            let base = Double(min(size.width, size.height)) / 2 * 0.9
            let lit = matches
            let sel = selected
            Canvas { ctx, sz in
                let c = CGPoint(x: sz.width / 2 + off.width, y: sz.height / 2 + off.height)
                func at(_ p: BrainMapPoint) -> CGPoint {
                    return CGPoint(x: c.x + p.x * base * z, y: c.y + p.y * base * z)
                }
                for e in graph.edges {
                    guard let a = positions[e.a], let b = positions[e.b] else { continue }
                    var path = Path()
                    path.move(to: at(a))
                    path.addLine(to: at(b))
                    let touches = sel != nil && (e.a == sel || e.b == sel)
                    ctx.stroke(path, with: .color(.white.opacity(touches ? 0.7 : 0.12)), lineWidth: touches ? 1.5 : 0.6)
                }
                for n in graph.nodes {
                    guard let p = positions[n.id] else { continue }
                    let pt = at(p)
                    let r = CGFloat(3 + min(6, max(0, n.weight).squareRoot() * 1.2))
                    let dim = lit != nil && !(lit!.contains(n.id))
                    let colour = Color(brainHex: BrainMap.kindColours[n.kind] ?? "#c7c7cc")
                    ctx.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)),
                             with: .color(colour.opacity(dim ? 0.15 : 0.95)))
                    if n.id == sel {
                        ctx.stroke(Path(ellipseIn: CGRect(x: pt.x - r - 4, y: pt.y - r - 4, width: r * 2 + 8, height: r * 2 + 8)),
                                   with: .color(.white), lineWidth: 2)
                    }
                    if z >= 1.6 || n.id == sel {
                        ctx.draw(Text(n.label).font(.caption2).foregroundStyle(Color.white.opacity(dim ? 0.2 : 0.85)),
                                 at: CGPoint(x: pt.x, y: pt.y + r + 8))
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { v in livePan = v.translation }
                    .onEnded { v in
                        pan = CGSize(width: pan.width + v.translation.width, height: pan.height + v.translation.height)
                        livePan = .zero
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { v in liveZoom = v.magnification }
                    .onEnded { v in
                        zoom = BrainMap.clampZoom(zoom * v.magnification)
                        liveZoom = 1
                    }
            )
            .simultaneousGesture(
                SpatialTapGesture().onEnded { tap in
                    let cx = Double(size.width / 2 + off.width), cy = Double(size.height / 2 + off.height)
                    let u = BrainMapPoint(x: (Double(tap.location.x) - cx) / (base * z),
                                          y: (Double(tap.location.y) - cy) / (base * z))
                    selected = BrainMap.nearest(to: u, in: positions, maxDistance: 24 / (base * z))
                }
            )
        }
        .accessibilityLabel("Your memories as a map. Drag to move it, pinch to zoom, tap a memory to read it.")
    }

    private var lookPicker: some View {
        HStack(spacing: 8) {
            ForEach([BrainMapLook.brain, BrainMapLook.galaxy], id: \.rawValue) { l in
                Button {
                    mapLook = l
                } label: {
                    Text(l == .brain ? "Brain" : "Galaxy")
                        .font(look.caption)
                        .foregroundStyle(mapLook == l ? Color.black : Color.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(mapLook == l ? Color.white : Color.white.opacity(0.15), in: Capsule())
                }
                .accessibilityAddTraits(mapLook == l ? .isSelected : [])
            }
            Spacer()
            if zoom != 1 || pan != .zero {
                Button("Reset") {
                    zoom = 1
                    pan = .zero
                }
                .font(look.caption)
                .foregroundStyle(Color.white)
                .frame(minHeight: 32)
            }
        }
        .padding(10)
    }

    // MARK: The sheet for one memory

    private func sheetView(_ s: BrainMapSheet) -> some View {
        VStack {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(s.kind).font(look.caption).foregroundStyle(look.palette.ink2)
                    Spacer()
                    Button {
                        selected = nil
                    } label: {
                        Label("Close", systemImage: "xmark")
                            .font(look.caption)
                            .foregroundStyle(look.palette.ink)
                            .frame(minHeight: 44)
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(s.label).font(look.heading).foregroundStyle(look.palette.ink)
                        ForEach(Array(s.details.enumerated()), id: \.offset) { pair in
                            Text(pair.element).font(look.body).foregroundStyle(look.palette.ink)
                        }
                        if !s.learned.isEmpty {
                            Text(s.learned).font(look.caption).foregroundStyle(look.palette.ink2)
                        }
                        if !s.linked.isEmpty {
                            Text("Linked to").font(look.caption).foregroundStyle(look.palette.ink2).padding(.top, 4)
                            FlowRow(s.linked) { l in
                                Button {
                                    selected = l.id
                                } label: {
                                    Text(l.label)
                                        .font(look.caption)
                                        .foregroundStyle(look.palette.ink)
                                        .padding(.horizontal, 10)
                                        .frame(minHeight: 36)
                                        .background(look.palette.surface2, in: Capsule())
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(14)
            .frame(maxHeight: 280)
            .background(look.palette.page, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
            .padding(8)
        }
    }

    // MARK: Notes when there is no picture

    @ViewBuilder
    private var note: some View {
        VStack(spacing: 12) {
            switch phase {
            case .loading:
                Text("Opening the map.").font(look.body).foregroundStyle(Color.white.opacity(0.8))
            case .failed:
                Text("Can't reach your laptop").font(look.heading).foregroundStyle(Color.white)
                Text("Brain opens when the laptop is on.").font(look.body).foregroundStyle(Color.white.opacity(0.8))
                PillButton("Try Again", style: .secondary) { tries += 1 }
            case .ready:
                Text("Nothing here yet").font(look.heading).foregroundStyle(Color.white)
                Text("Atlas learns as you talk. You can also bring in your old chats from ChatGPT or Claude.")
                    .font(look.body)
                    .foregroundStyle(Color.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                PillButton("Bring in your history", style: .secondary, action: onImport)
                PillButton("Show the list", style: .secondary, action: onList)
            }
        }
        .padding(24)
    }

    private func load() async {
        guard let link = try? model.requireLink() else {
            if phase != .ready { phase = .failed }
            return
        }
        do {
            let r = try await AtlasAPI.brainMap(link)
            guard r["nodes"] is [Any] else {
                phase = .failed
                return
            }
            raw = r
            graph = BrainMap.graph(from: r)
            kinds = BrainMap.kinds(from: r)
            now = JSON.double(r["now"]) ?? Date().timeIntervalSince1970
            positions = BrainMap.layout(graph, look: mapLook)
            if let s = selected, !graph.nodes.contains(where: { $0.id == s }) { selected = nil }
            phase = .ready
        } catch {
            if phase != .ready { phase = .failed }
        }
    }
}

/// Chips that wrap onto new lines.
struct FlowRow<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    init(_ items: [Item], @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.content = content
    }

    var body: some View {
        WrapLayout(spacing: 8) {
            ForEach(items) { content($0) }
        }
    }
}

extension BrainMapLink: Identifiable {}

private struct WrapLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        return arrange(width: width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (i, p) in result.points.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxW: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > width {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            maxW = max(maxW, x - spacing)
        }
        return (CGSize(width: maxW, height: y + rowH), points)
    }
}
