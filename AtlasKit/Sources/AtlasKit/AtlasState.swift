import Foundation

/// Everything the phone knows about the laptop, rebuilt from the hello snapshot and the events after it.
public struct AtlasState {
    public var version: String = ""
    public var lookTheme: String = "notebook"
    public var lookMode: String = "system"
    public var soundsEnabled: Bool = true
    public var todos: [Todo] = []
    public var timers: [AtlasTimer] = []
    public var events: [CalEvent] = []
    public var notes: [Note] = []
    public var confirms: [Confirm] = []
    public var permissions: [Permission] = []
    public var agents: [AgentSession] = []
    public var media: Media?
    public var shelf: [ShelfItem] = []
    public var away: Away?
    public var clipboard: [Clip] = []
    public var phoneDevice: String = ""

    public init() {}

    public static let themes: [String] = ["notebook", "halo", "native", "quiet"]
    public static let modes: [String] = ["system", "light", "dark"]

    static func theme(_ v: Any?) -> String {
        if let s = v as? String, themes.contains(s) { return s }
        return "notebook"
    }

    static func mode(_ v: Any?) -> String {
        if let s = v as? String, modes.contains(s) { return s }
        return "system"
    }

    public static func fromSnapshot(_ json: [String: Any]) -> AtlasState {
        var s = AtlasState()
        s.version = JSON.string(json["version"]) ?? ""
        s.applySettings(JSON.dict(json["settings"]))
        s.todos = JSON.dicts(json["todos"]).compactMap { Todo(json: $0) }
        s.timers = JSON.dicts(json["timers"]).compactMap { AtlasTimer(json: $0) }
        s.events = JSON.dicts(json["events"]).compactMap { CalEvent(json: $0) }
        s.notes = JSON.dicts(json["notes"]).compactMap { Note(json: $0) }
        s.confirms = JSON.dicts(json["confirms"]).compactMap { Confirm(json: $0) }
        s.permissions = JSON.dicts(json["permissions"]).compactMap { Permission(json: $0) }
        s.agents = JSON.dicts(json["agents"]).compactMap { AgentSession(json: $0) }
        if let m = JSON.dict(json["media"]) { s.media = Media(json: m) }
        s.shelf = JSON.dicts(json["shelf"]).compactMap { ShelfItem(json: $0) }
        if let a = JSON.dict(json["away"]) { s.away = Away(json: a) }
        s.clipboard = JSON.dicts(json["clipboard"]).compactMap { Clip(json: $0) }
        s.phoneDevice = JSON.string(JSON.dict(json["phone"])?["device"]) ?? ""
        return s
    }

    private mutating func applySettings(_ settings: [String: Any]?) {
        guard let st = settings else { return }
        if let v = st["look.theme"] { lookTheme = AtlasState.theme(v) }
        if let v = st["look.mode"] { lookMode = AtlasState.mode(v) }
        if let v = JSON.bool(st["sounds.enabled"]) { soundsEnabled = v }
    }

    /// The state after one event. Pure: the same state and event always give the same answer.
    public func reducing(_ e: AtlasEvent) -> AtlasState {
        var s = self
        let p = e.payload
        switch e.type {
        case "hello":
            return AtlasState.fromSnapshot(p)
        case "notes.state":
            if p["notes"] != nil { s.notes = JSON.dicts(p["notes"]).compactMap { Note(json: $0) } }
            if p["todos"] != nil { s.todos = JSON.dicts(p["todos"]).compactMap { Todo(json: $0) } }
            if p["timers"] != nil { s.timers = JSON.dicts(p["timers"]).compactMap { AtlasTimer(json: $0) } }
            if p["events"] != nil { s.events = JSON.dicts(p["events"]).compactMap { CalEvent(json: $0) } }
        case "confirm.request":
            if let c = Confirm(json: p) {
                s.confirms.removeAll { $0.id == c.id }
                s.confirms.append(c)
            }
        case "confirm.closed":
            if let id = JSON.idString(p["id"]) { s.confirms.removeAll { $0.id == id } }
        case "agent.permission":
            if let x = Permission(json: p) {
                s.permissions.removeAll { $0.id == x.id }
                s.permissions.append(x)
            }
        case "agent.permission.closed":
            if let id = JSON.idString(p["id"]) { s.permissions.removeAll { $0.id == id } }
        case "agent.session":
            if let a = AgentSession(json: p) {
                if let i = s.agents.firstIndex(where: { $0.id == a.id }) {
                    s.agents[i] = a
                } else {
                    s.agents.append(a)
                }
            }
        case "agent.session.removed":
            if let id = JSON.idString(p["session_id"]) ?? JSON.idString(p["id"]) {
                s.agents.removeAll { $0.id == id }
            }
        case "media.state":
            if let m = JSON.dict(p["media"]) { s.media = Media(json: m) } else { s.media = nil }
        case "shelf.changed":
            s.shelf = JSON.dicts(p["items"]).compactMap { ShelfItem(json: $0) }
        case "away.state":
            s.away = Away(json: JSON.dict(p["away"]) ?? p)
        case "settings.changed":
            s.applySettings(JSON.dict(p["settings"]) ?? p)
        case "clipboard.added", "clipboard.changed":
            if p["items"] != nil {
                s.clipboard = JSON.dicts(p["items"]).compactMap { Clip(json: $0) }
            } else if let c = Clip(json: JSON.dict(p["item"]) ?? p) {
                if let i = s.clipboard.firstIndex(where: { $0.id == c.id }) {
                    s.clipboard[i] = c
                } else {
                    s.clipboard.insert(c, at: 0)
                }
            }
        default:
            break
        }
        return s
    }
}
