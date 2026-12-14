import Foundation

/// One memory on the brain map (what the laptop's "phone.brain.map" sends: no source, no forget).
public struct BrainMapNode: Equatable {
    public var id: String
    public var kind: String
    public var label: String
    public var detail: String
    public var details: [String]
    public var learnedAt: Double?
    public var weight: Double
}

public struct BrainMapEdge: Equatable {
    public var a: String
    public var b: String
    public var why: String
}

public struct BrainMapGraph: Equatable {
    public var nodes: [BrainMapNode]
    public var edges: [BrainMapEdge]
    public static let empty = BrainMapGraph(nodes: [], edges: [])
}

public struct BrainMapLink: Equatable {
    public var id: String
    public var label: String
}

/// The words for one memory's sheet.
public struct BrainMapSheet: Equatable {
    public var kind: String
    public var label: String
    public var details: [String]
    public var learned: String
    public var linked: [BrainMapLink]
}

public enum BrainMapLook: String { case brain, galaxy }

public struct BrainMapPoint: Equatable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

/// The phone's Brain map without the drawing: the laptop's answer turned into a safe graph, the words for the tap
/// sheet, which memories a search lights up, and a flat layout. Same rules as the web's brainMapModel.ts.
public enum BrainMap {
    /// Kind ids and their names, in the web's order (brain/layout.ts KIND_NAMES).
    public static let kindNames: [(id: String, name: String)] = [
        ("you", "You"), ("person", "People"), ("place", "Places"), ("project", "Projects"), ("app", "Apps and sites"),
        ("music", "Music"), ("habit", "Habits"), ("pref", "Preferences"), ("reminder", "Reminders"),
        ("research", "Research"), ("chat", "Chats"),
    ]

    /// The picture is always on black, so these are the web's dark colours.
    public static let kindColours: [String: String] = [
        "you": "#ffffff", "person": "#ffb86b", "place": "#6be3c2", "project": "#8b9cff", "app": "#5ac8fa",
        "music": "#ff6bd6", "habit": "#ffd60a", "pref": "#bf9bff", "reminder": "#ff8a5c", "research": "#30d158",
        "chat": "#c7c7cc",
    ]

    static let maxLinked = 8
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    static func name(ofKind kind: String) -> String {
        return kindNames.first { $0.id == kind }?.name ?? ""
    }

    /// Every field gets a safe value; repeated ids, unknown kinds and edges to nowhere are dropped or fixed.
    public static func graph(from r: [String: Any]?) -> BrainMapGraph {
        guard let r = r else { return .empty }
        var nodes: [BrainMapNode] = []
        var seen = Set<String>()
        for n in JSON.dicts(r["nodes"]) {
            guard let id = n["id"] as? String, !seen.contains(id) else { continue }
            seen.insert(id)
            var kind = (n["kind"] as? String) ?? "chat"
            if name(ofKind: kind).isEmpty { kind = "chat" }
            var weight = JSON.double(n["weight"]) ?? 1
            if !weight.isFinite { weight = 1 }
            var learned = JSON.double(n["learned_at"])
            if let l = learned, !l.isFinite { learned = nil }
            let details = (n["details"] as? [Any])?.map { "\($0)" } ?? []
            nodes.append(BrainMapNode(
                id: id, kind: kind, label: (n["label"] as? String) ?? "", detail: (n["detail"] as? String) ?? "",
                details: details, learnedAt: learned, weight: weight))
        }
        var edges: [BrainMapEdge] = []
        for e in JSON.dicts(r["edges"]) {
            guard let a = e["a"] as? String, let b = e["b"] as? String, a != b,
                  seen.contains(a), seen.contains(b) else { continue }
            edges.append(BrainMapEdge(a: a, b: b, why: (e["why"] as? String) ?? ""))
        }
        return BrainMapGraph(nodes: nodes, edges: edges)
    }

    /// The names the laptop sent for each kind.
    public static func kinds(from r: [String: Any]?) -> [String: String] {
        guard let d = JSON.dict(r?["kinds"]) else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in d { if let s = v as? String { out[k] = s } }
        return out
    }

    /// The map has nothing worth drawing: the laptop said so, or one memory or none.
    public static func isEmpty(_ r: [String: Any]?, graph: BrainMapGraph) -> Bool {
        return JSON.bool(r?["empty"]) == true || graph.nodes.count <= 1
    }

    /// "Learned today", "Learned yesterday", "Learned 3 days ago", "Learned on 12 Nov" (with the year when not this one).
    public static func learnedWords(_ at: Double?, now: Double, calendar: Calendar = .current) -> String {
        guard let at = at, at.isFinite, at > 0 else { return "" }
        let d = Date(timeIntervalSince1970: at)
        let n = Date(timeIntervalSince1970: now)
        let startD = calendar.startOfDay(for: d)
        let startN = calendar.startOfDay(for: n)
        let days = Int((startN.timeIntervalSince(startD) / 86_400).rounded())
        if days <= 0 { return "Learned today" }
        if days == 1 { return "Learned yesterday" }
        if days < 7 { return "Learned \(days) days ago" }
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        let nowYear = calendar.component(.year, from: n)
        let date = "\(c.day ?? 1) \(months[max(0, min(11, (c.month ?? 1) - 1))])"
        return "Learned on " + ((c.year ?? nowYear) == nowYear ? date : "\(date) \(c.year ?? nowYear)")
    }

    /// The words for one memory's sheet, or nil when it isn't in the map. Linked: at most 8, heaviest first.
    public static func sheet(for id: String, graph: BrainMapGraph, kinds: [String: String], now: Double,
                             calendar: Calendar = .current) -> BrainMapSheet? {
        guard let node = graph.nodes.first(where: { $0.id == id }) else { return nil }
        var near = Set<String>()
        for e in graph.edges {
            if e.a == id { near.insert(e.b) } else if e.b == id { near.insert(e.a) }
        }
        let linked = graph.nodes
            .filter { near.contains($0.id) }
            .sorted { $0.weight != $1.weight ? $0.weight > $1.weight : $0.label.localizedCompare($1.label) == .orderedAscending }
            .prefix(maxLinked)
            .map { BrainMapLink(id: $0.id, label: $0.label) }
        let details = !node.details.isEmpty ? node.details : (node.detail.isEmpty ? [] : [node.detail])
        let kindName = kinds[node.kind].flatMap { $0.isEmpty ? nil : $0 } ?? name(ofKind: node.kind)
        return BrainMapSheet(kind: kindName, label: node.label, details: details,
                             learned: learnedWords(node.learnedAt, now: now, calendar: calendar), linked: Array(linked))
    }

    /// The memories whose name or details hold the words searched for (any case); nil when nothing is searched.
    public static func matchIds(_ query: String, graph: BrainMapGraph) -> Set<String>? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return nil }
        var out = Set<String>()
        for n in graph.nodes {
            if n.label.lowercased().contains(q) || n.detail.lowercased().contains(q)
                || n.details.contains(where: { $0.lowercased().contains(q) }) { out.insert(n.id) }
        }
        return out
    }

    // MARK: Layout

    /// A flat map in a box from -1 to 1. Each kind has its own wedge; "you" sits in the middle; heavier memories sit
    /// nearer the middle; linked ones are pulled a little together. The same graph always gives the same picture.
    public static func layout(_ graph: BrainMapGraph, look: BrainMapLook = .brain) -> [String: BrainMapPoint] {
        var pos: [String: BrainMapPoint] = [:]
        let present = kindNames.map { $0.id }.filter { k in graph.nodes.contains { $0.kind == k } }
        let wedgeKinds = present.filter { $0 != "you" }
        let wedge = wedgeKinds.isEmpty ? 2 * Double.pi : 2 * Double.pi / Double(wedgeKinds.count)
        let golden = 0.6180339887
        let you = graph.nodes.filter { $0.kind == "you" }
        for (i, n) in you.enumerated() {
            let r = you.count == 1 ? 0 : 0.06
            let a = 2 * Double.pi * Double(i) / Double(max(1, you.count))
            pos[n.id] = BrainMapPoint(x: r * cos(a), y: r * sin(a))
        }
        for (ki, kind) in wedgeKinds.enumerated() {
            let group = graph.nodes.filter { $0.kind == kind }
                .sorted { $0.weight != $1.weight ? $0.weight > $1.weight : $0.id < $1.id }
            let centre = wedge * (Double(ki) + 0.5)
            for (j, n) in group.enumerated() {
                let t = (Double(j) + 0.5) / Double(group.count)
                let r = 0.22 + 0.72 * t.squareRoot()
                let spread = (Double(j) * golden).truncatingRemainder(dividingBy: 1) - 0.5
                var a = centre + spread * wedge * 0.85
                if look == .galaxy { a += r * 2.4 }
                pos[n.id] = BrainMapPoint(x: r * cos(a), y: r * sin(a))
            }
        }
        // Linked memories pull a little together.
        for _ in 0..<6 {
            var move: [String: (Double, Double)] = [:]
            for e in graph.edges {
                guard let p = pos[e.a], let q = pos[e.b] else { continue }
                let dx = (q.x - p.x) * 0.06, dy = (q.y - p.y) * 0.06
                let ma = move[e.a] ?? (0, 0), mb = move[e.b] ?? (0, 0)
                move[e.a] = (ma.0 + dx, ma.1 + dy)
                move[e.b] = (mb.0 - dx, mb.1 - dy)
            }
            for n in graph.nodes where n.kind != "you" {
                guard let m = move[n.id], var p = pos[n.id] else { continue }
                p.x += m.0; p.y += m.1
                pos[n.id] = p
            }
        }
        // Keep everything inside the box.
        for (k, p) in pos {
            let len = (p.x * p.x + p.y * p.y).squareRoot()
            if len > 1 { pos[k] = BrainMapPoint(x: p.x / len, y: p.y / len) }
        }
        return pos
    }

    /// The memory nearest to a touch (in the layout's -1...1 space), within `maxDistance`; nil when none is close.
    public static func nearest(to point: BrainMapPoint, in positions: [String: BrainMapPoint],
                               maxDistance: Double) -> String? {
        var best: String?
        var bestD = maxDistance
        for (id, p) in positions.sorted(by: { $0.key < $1.key }) {
            let d = ((p.x - point.x) * (p.x - point.x) + (p.y - point.y) * (p.y - point.y)).squareRoot()
            if d <= bestD { bestD = d; best = id }
        }
        return best
    }

    /// Zoom stays between a half and eight times.
    public static func clampZoom(_ z: Double) -> Double {
        if !z.isFinite { return 1 }
        return min(8, max(0.5, z))
    }
}
