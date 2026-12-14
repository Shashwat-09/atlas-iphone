import Foundation

// Data the laptop sends. Every init is tolerant: ints or text for ids, 0/1 for booleans, missing fields get a default.

public struct Todo: Equatable {
    public var id: Int
    public var text: String
    public var done: Bool
    public var dueAt: Double?
    public var doneAt: Double?
    public var createdAt: Double?
    public var notified: Bool

    public init(id: Int, text: String, done: Bool = false, dueAt: Double? = nil, doneAt: Double? = nil,
                createdAt: Double? = nil, notified: Bool = false) {
        self.id = id
        self.text = text
        self.done = done
        self.dueAt = dueAt
        self.doneAt = doneAt
        self.createdAt = createdAt
        self.notified = notified
    }

    public init?(json: [String: Any]) {
        guard let id = JSON.int(json["id"]) else { return nil }
        self.id = id
        self.text = JSON.string(json["text"]) ?? ""
        self.done = JSON.bool(json["done"]) ?? false
        self.dueAt = JSON.double(json["due_at"])
        self.doneAt = JSON.double(json["done_at"])
        self.createdAt = JSON.double(json["created_at"])
        self.notified = JSON.bool(json["notified"]) ?? false
    }
}

public struct AtlasTimer: Equatable {
    public var id: Int
    public var label: String
    public var firesAt: Double
    public var done: Bool

    public init?(json: [String: Any]) {
        guard let id = JSON.int(json["id"]) else { return nil }
        self.id = id
        self.label = JSON.string(json["label"]) ?? ""
        self.firesAt = JSON.double(json["fires_at"]) ?? 0
        self.done = JSON.bool(json["done"]) ?? false
    }

    public func isRunning(now: Double) -> Bool { return !done && firesAt > now }
}

public struct CalEvent: Equatable {
    public var id: Int
    public var title: String
    public var startAt: Double
    public var endAt: Double?
    public var notes: String?
    public var sent: Bool

    public init?(json: [String: Any]) {
        guard let id = JSON.int(json["id"]) else { return nil }
        self.id = id
        self.title = JSON.string(json["title"]) ?? ""
        self.startAt = JSON.double(json["start_at"]) ?? 0
        self.endAt = JSON.double(json["end_at"])
        self.notes = JSON.string(json["notes"])
        self.sent = JSON.bool(json["sent"]) ?? false
    }
}

public struct Note: Equatable {
    public var id: Int
    public var bodyMd: String
    public var createdAt: Double
    public var updatedAt: Double

    public init?(json: [String: Any]) {
        guard let id = JSON.int(json["id"]) else { return nil }
        self.id = id
        self.bodyMd = JSON.string(json["body_md"]) ?? ""
        self.createdAt = JSON.double(json["created_at"]) ?? 0
        self.updatedAt = JSON.double(json["updated_at"]) ?? self.createdAt
    }
}

public struct Clip: Equatable {
    public var id: Int
    public var kind: String
    public var text: String
    public var sourceApp: String
    public var pinned: Bool
    public var createdAt: Double
    public var filePath: String?

    public init?(json: [String: Any]) {
        guard let id = JSON.int(json["id"]) else { return nil }
        self.id = id
        self.kind = JSON.string(json["kind"]) ?? "text"
        self.text = JSON.string(json["text"]) ?? ""
        self.sourceApp = JSON.string(json["source_app"]) ?? ""
        self.pinned = JSON.bool(json["pinned"]) ?? false
        self.createdAt = JSON.double(json["created_at"]) ?? 0
        self.filePath = JSON.string(json["file_path"])
    }

    /// The first line, for the Home card.
    public var firstLine: String {
        let line = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first
        return line.map { String($0) } ?? ""
    }
}

public struct ConfirmReply: Equatable {
    public var to: String
    public var text: String
    public var group: String
    public var app: String
    public var via: String

    public init(json: [String: Any]) {
        self.to = JSON.string(json["to"]) ?? ""
        self.text = JSON.string(json["text"]) ?? ""
        self.group = JSON.string(json["group"]) ?? ""
        self.app = JSON.string(json["app"]) ?? ""
        self.via = JSON.string(json["via"]) ?? ""
    }
}

public struct Confirm: Equatable {
    public var id: String
    public var kind: String
    public var title: String
    public var detail: String
    public var options: [String]
    public var timeout: Double?
    public var codes: [String]
    public var reply: ConfirmReply?

    public init?(json: [String: Any]) {
        guard let id = JSON.idString(json["id"]) else { return nil }
        self.id = id
        self.kind = JSON.string(json["kind"]) ?? ""
        self.title = JSON.string(json["title"]) ?? ""
        self.detail = JSON.string(json["detail"]) ?? ""
        var opts: [String] = []
        if let arr = json["options"] as? [Any] {
            for o in arr {
                if let s = o as? String {
                    opts.append(s)
                } else if let d = o as? [String: Any], let s = JSON.string(d["label"]) ?? JSON.string(d["value"]) {
                    opts.append(s)
                }
            }
        }
        self.options = opts
        self.timeout = JSON.double(json["timeout"])
        self.codes = JSON.strings(json["codes"])
        if let r = JSON.dict(json["reply"]) { self.reply = ConfirmReply(json: r) } else { self.reply = nil }
    }

    /// Reply cards say Send / Don't send; the rest Allow / Deny.
    public var isReplySend: Bool { return kind == "reply_send" }
    public var yesChoice: String { return isReplySend ? "send" : "allow" }
    public var noChoice: String { return isReplySend ? "cancel" : "deny" }
}

public struct PermissionOption: Equatable {
    public var label: String
    public var description: String

    public init(json: [String: Any]) {
        self.label = JSON.string(json["label"]) ?? ""
        self.description = JSON.string(json["description"]) ?? ""
    }
}

public struct PermissionQuestion: Equatable {
    public var question: String
    public var header: String
    public var multiSelect: Bool
    public var options: [PermissionOption]

    public init(json: [String: Any]) {
        self.question = JSON.string(json["question"]) ?? ""
        self.header = JSON.string(json["header"]) ?? ""
        self.multiSelect = JSON.bool(json["multiSelect"]) ?? false
        self.options = JSON.dicts(json["options"]).map { PermissionOption(json: $0) }
    }
}

public struct Permission: Equatable {
    public var id: String
    public var agent: String
    public var sessionId: String
    public var project: String
    public var tool: String
    public var summary: String
    public var detail: String
    public var canAlways: Bool
    public var expiresAt: Double?
    public var kind: String
    public var questions: [PermissionQuestion]

    public init?(json: [String: Any]) {
        guard let id = JSON.idString(json["id"]) else { return nil }
        self.id = id
        self.agent = JSON.string(json["agent"]) ?? ""
        self.sessionId = JSON.idString(json["session_id"]) ?? ""
        self.project = JSON.string(json["project"]) ?? ""
        self.tool = JSON.string(json["tool"]) ?? ""
        self.summary = JSON.string(json["summary"]) ?? ""
        self.detail = JSON.string(json["detail"]) ?? ""
        self.canAlways = JSON.bool(json["can_always"]) ?? false
        self.expiresAt = JSON.double(json["expires_at"])
        self.kind = JSON.string(json["kind"]) ?? "permission"
        self.questions = JSON.dicts(json["questions"]).map { PermissionQuestion(json: $0) }
    }
}

public struct AgentSession: Equatable {
    public var id: String
    public var agent: String
    public var project: String
    public var status: String
    public var lastAction: String
    public var lastEventAt: Double
    public var lastTool: String
    public var turnOver: Bool

    public init?(json: [String: Any]) {
        guard let id = JSON.idString(json["id"]) else { return nil }
        self.id = id
        self.agent = JSON.string(json["agent"]) ?? ""
        self.project = JSON.string(json["project"]) ?? ""
        self.status = JSON.string(json["status"]) ?? "idle"
        self.lastAction = JSON.string(json["last_action"]) ?? ""
        self.lastEventAt = JSON.double(json["last_event_at"]) ?? 0
        self.lastTool = JSON.string(json["last_tool"]) ?? ""
        self.turnOver = JSON.bool(json["turn_over"]) ?? false
    }
}

public struct Media: Equatable {
    public var title: String
    public var artist: String
    public var app: String
    public var playing: Bool

    public init?(json: [String: Any]) {
        let title = JSON.string(json["title"]) ?? ""
        let artist = JSON.string(json["artist"]) ?? ""
        if title.isEmpty && artist.isEmpty { return nil }
        self.title = title
        self.artist = artist
        self.app = JSON.string(json["app"]) ?? ""
        self.playing = JSON.bool(json["playing"]) ?? false
    }
}

public struct ShelfItem: Equatable {
    public var id: Int
    public var name: String
    public var size: Int
    public var addedAt: Double
    public var path: String

    public init?(json: [String: Any]) {
        guard let id = JSON.int(json["id"]) else { return nil }
        self.id = id
        self.name = JSON.string(json["name"]) ?? ""
        self.size = JSON.int(json["size"]) ?? 0
        self.addedAt = JSON.double(json["added_at"]) ?? 0
        self.path = JSON.string(json["path"]) ?? ""
    }
}

public struct Away: Equatable {
    public var on: Bool
    public var since: Double?
    public var by: String
    public var pinSet: Bool
    public var fails: Int
    public var wait: Double
    public var phoneInput: Bool
    public var locked: Bool
    public var covered: Bool
    public var blocking: Bool

    public init(json: [String: Any]) {
        self.on = JSON.bool(json["on"]) ?? false
        self.since = JSON.double(json["since"])
        self.by = JSON.string(json["by"]) ?? ""
        self.pinSet = JSON.bool(json["pin_set"]) ?? false
        self.fails = JSON.int(json["fails"]) ?? 0
        self.wait = JSON.double(json["wait"]) ?? 0
        self.phoneInput = JSON.bool(json["phone_input"]) ?? false
        self.locked = JSON.bool(json["locked"]) ?? false
        self.covered = JSON.bool(json["covered"]) ?? false
        self.blocking = JSON.bool(json["blocking"]) ?? false
    }
}

// MARK: Home

public struct CalendarItem: Equatable {
    public var id: String
    public var title: String
    public var startAt: Double
    public var endAt: Double?
    public var notes: String
    public var source: String

    public init?(json: [String: Any]) {
        guard let id = JSON.idString(json["id"]) else { return nil }
        self.id = id
        self.title = JSON.string(json["title"]) ?? ""
        self.startAt = JSON.double(json["start_at"]) ?? 0
        self.endAt = JSON.double(json["end_at"])
        self.notes = JSON.string(json["notes"]) ?? ""
        self.source = JSON.string(json["source"]) ?? "atlas"
    }
}

public struct Focus: Equatable {
    public var name: String
    public var startedAt: Double?
    public var endsAt: Double?

    public init(json: [String: Any]) {
        self.name = JSON.string(json["name"]) ?? "Focus"
        self.startedAt = JSON.double(json["started_at"])
        self.endsAt = JSON.double(json["ends_at"])
    }
}

public struct Streak: Equatable {
    public var days: Int
    public var today: Bool

    public init(json: [String: Any]) {
        self.days = JSON.int(json["days"]) ?? 0
        self.today = JSON.bool(json["today"]) ?? false
    }
}

public struct Weather: Equatable {
    public var tempC: Double
    public var desc: String
    public var highC: Double?
    public var lowC: Double?
    public var rainPct: Double?

    public init?(json: [String: Any]) {
        guard let t = JSON.double(json["temp_c"]) else { return nil }
        self.tempC = t
        self.desc = JSON.string(json["desc"]) ?? ""
        self.highC = JSON.double(json["high_c"])
        self.lowC = JSON.double(json["low_c"])
        self.rainPct = JSON.double(json["rain_pct"])
    }
}

public struct Today {
    public var now: Double
    public var calendar: [CalendarItem]
    public var focus: Focus?
    public var streak: Streak?
    public var weather: Weather?
    public var screen: String?

    public init?(json: [String: Any]) {
        self.now = JSON.double(json["now"]) ?? Date().timeIntervalSince1970
        self.calendar = JSON.dicts(json["calendar"]).compactMap { CalendarItem(json: $0) }
        if let f = JSON.dict(json["focus"]) { self.focus = Focus(json: f) } else { self.focus = nil }
        if let s = JSON.dict(json["streak"]) { self.streak = Streak(json: s) } else { self.streak = nil }
        if let w = JSON.dict(json["weather"]) { self.weather = Weather(json: w) } else { self.weather = nil }
        self.screen = JSON.string(json["screen"])
    }
}

// MARK: Save

public struct SaveBrief: Equatable {
    public var id: Int
    public var title: String
    public var kind: String
    public var source: String
    public var line: String
    public var collection: String
    public var savedAt: Double
    public var remindAt: Double?
    public var status: String
    public var partial: Bool
    public var tags: [String]
    public var topic: String
    public var state: String
    public var eventAt: Double?
    public var planAt: Double?
    public var place: String
    public var thingNames: [String]
    public var note: String
    public var cover: Bool

    public init?(json: [String: Any]) {
        guard let id = JSON.int(json["id"]) else { return nil }
        self.id = id
        self.title = JSON.string(json["title"]) ?? ""
        self.kind = JSON.string(json["kind"]) ?? "link"
        self.source = JSON.string(json["source"]) ?? ""
        self.line = JSON.string(json["line"]) ?? ""
        self.collection = JSON.string(json["collection"]) ?? ""
        self.savedAt = JSON.double(json["saved_at"]) ?? 0
        self.remindAt = JSON.double(json["remind_at"])
        self.status = JSON.string(json["status"]) ?? "ready"
        self.partial = JSON.bool(json["partial"]) ?? false
        self.tags = JSON.strings(json["tags"])
        self.topic = JSON.string(json["topic"]) ?? ""
        self.state = JSON.string(json["state"]) ?? ""
        self.eventAt = JSON.double(json["event_at"])
        self.planAt = JSON.double(json["plan_at"])
        self.place = JSON.string(json["place"]) ?? ""
        self.thingNames = JSON.strings(json["thing_names"])
        self.note = JSON.string(json["note"]) ?? ""
        self.cover = JSON.bool(json["cover"]) ?? false
    }

    /// Where the cover picture comes from (only when `cover` is true).
    public var coverPath: String { return "/api/save/cover/\(id)" }
}

public struct SaveThing: Equatable {
    public var id: Int
    public var itemId: Int
    public var name: String
    public var topic: String
    public var site: String
    public var about: String
    public var quote: String
    public var state: String
    public var rating: Int?
    public var thoughts: String
    public var note: String

    public init?(json: [String: Any]) {
        guard let id = JSON.int(json["id"]) else { return nil }
        self.id = id
        self.itemId = JSON.int(json["item_id"]) ?? 0
        self.name = JSON.string(json["name"]) ?? ""
        self.topic = JSON.string(json["topic"]) ?? ""
        self.site = JSON.string(json["site"]) ?? ""
        self.about = JSON.string(json["about"]) ?? ""
        self.quote = JSON.string(json["quote"]) ?? ""
        self.state = JSON.string(json["state"]) ?? ""
        self.rating = JSON.int(json["rating"])
        self.thoughts = JSON.string(json["thoughts"]) ?? ""
        self.note = JSON.string(json["note"]) ?? ""
    }
}

public struct SaveFull {
    public var brief: SaveBrief
    public var url: String
    public var caption: String
    public var transcript: String
    public var summary: String
    public var note: String
    public var fileName: String
    public var problem: String
    public var takeaways: [String]
    public var things: [SaveThing]

    /// `json` is the item object itself (the reply's "item").
    public init?(json: [String: Any]) {
        guard let b = SaveBrief(json: json) else { return nil }
        self.brief = b
        self.url = JSON.string(json["url"]) ?? ""
        self.caption = JSON.string(json["caption"]) ?? ""
        self.transcript = JSON.string(json["transcript"]) ?? ""
        self.summary = JSON.string(json["summary"]) ?? ""
        self.note = JSON.string(json["note"]) ?? ""
        self.fileName = JSON.string(json["file_name"]) ?? ""
        self.problem = JSON.string(json["problem"]) ?? ""
        self.takeaways = JSON.strings(json["takeaways"])
        self.things = JSON.dicts(json["things"]).compactMap { SaveThing(json: $0) }
    }
}

public struct SaveCollection: Equatable {
    public var name: String
    public var count: Int
}

public struct SaveList {
    public var items: [SaveBrief]
    public var collections: [SaveCollection]
    public var counts: [String: Int]
    public var topics: [String: Int]
    public var total: Int
    public var plan: [SaveBrief]
    public var places: [SaveBrief]

    public init(json: [String: Any]) {
        self.items = JSON.dicts(json["items"]).compactMap { SaveBrief(json: $0) }
        self.collections = JSON.dicts(json["collections"]).map {
            SaveCollection(name: JSON.string($0["name"]) ?? "", count: JSON.int($0["count"]) ?? 0)
        }
        var counts: [String: Int] = [:]
        if let d = JSON.dict(json["counts"]) { for (k, v) in d { if let n = JSON.int(v) { counts[k] = n } } }
        self.counts = counts
        var topics: [String: Int] = [:]
        if let d = JSON.dict(json["topics"]) { for (k, v) in d { if let n = JSON.int(v) { topics[k] = n } } }
        self.topics = topics
        self.total = JSON.int(json["total"]) ?? self.items.count
        self.plan = JSON.dicts(json["plan"]).compactMap { SaveBrief(json: $0) }
        self.places = JSON.dicts(json["places"]).compactMap { SaveBrief(json: $0) }
    }
}

public struct SaveSuggestion: Equatable {
    public var id: Int
    public var text: String
    public var action: String
}

public struct SaveToday {
    public var suggestion: SaveSuggestion?
    public var library: Int
    public var places: Int
    public var plan: Int

    public init(json: [String: Any]) {
        if let s = JSON.dict(json["suggestion"]), let id = JSON.int(s["id"]) {
            self.suggestion = SaveSuggestion(id: id, text: JSON.string(s["text"]) ?? "", action: JSON.string(s["action"]) ?? "open")
        } else {
            self.suggestion = nil
        }
        self.library = JSON.count(json["library"]) ?? 0
        self.places = JSON.count(json["places"]) ?? 0
        self.plan = JSON.count(json["plan"]) ?? 0
    }
}

public struct SaveAdded {
    public var id: Int?
    public var saved: Bool
    public var message: String

    public init(json: [String: Any]) {
        self.id = JSON.int(json["id"])
        self.saved = JSON.bool(json["saved"]) ?? (JSON.bool(json["ok"]) ?? false)
        self.message = JSON.string(json["message"]) ?? ""
    }
}

// MARK: Chat

public struct ChatSent: Equatable {
    public var rid: Int
    public var conv: String
    public var ignored: Bool

    public init(json: [String: Any]) {
        self.rid = JSON.int(json["rid"]) ?? 0
        self.conv = JSON.idString(json["conv"]) ?? ""
        self.ignored = JSON.bool(json["ignored"]) ?? false
    }
}

public struct ChatSource: Equatable {
    public var n: Int
    public var title: String
    public var url: String
    public var site: String
    public var quote: String?

    public init(json: [String: Any]) {
        self.n = JSON.int(json["n"]) ?? 0
        self.title = JSON.string(json["title"]) ?? ""
        self.url = JSON.string(json["url"]) ?? ""
        self.site = JSON.string(json["site"]) ?? ""
        self.quote = JSON.string(json["quote"])
    }
}

public struct ChatMessage {
    public var id: String
    public var role: String
    public var content: String
    public var tier: String
    public var createdAt: Double
    public var replyTo: String?
    public var sources: [ChatSource]
    public var kind: String

    public init?(json: [String: Any]) {
        guard let id = JSON.idString(json["id"]) else { return nil }
        self.id = id
        self.role = JSON.string(json["role"]) ?? "assistant"
        self.content = JSON.string(json["content"]) ?? ""
        self.tier = JSON.string(json["tier"]) ?? ""
        self.createdAt = JSON.double(json["created_at"]) ?? 0
        self.replyTo = JSON.idString(json["reply_to"])
        self.sources = JSON.dicts(json["sources"]).map { ChatSource(json: $0) }
        self.kind = JSON.string(json["kind"]) ?? "message"
    }
}

public struct Conversation: Equatable {
    public var conv: String
    public var title: String
    public var createdAt: Double
    public var updatedAt: Double
    public var lastAt: Double
    public var preview: String
    public var count: Int
    public var research: Int
    public var pinned: Bool
    public var source: String

    public init?(json: [String: Any]) {
        guard let conv = JSON.idString(json["conv"]) else { return nil }
        self.conv = conv
        self.title = JSON.string(json["title"]) ?? ""
        self.createdAt = JSON.double(json["created_at"]) ?? 0
        self.updatedAt = JSON.double(json["updated_at"]) ?? self.createdAt
        self.lastAt = JSON.double(json["last_at"]) ?? self.updatedAt
        self.preview = JSON.string(json["preview"]) ?? ""
        self.count = JSON.int(json["count"]) ?? 0
        self.research = JSON.count(json["research"]) ?? 0
        self.pinned = JSON.bool(json["pinned"]) ?? false
        self.source = JSON.string(json["source"]) ?? ""
    }
}

public struct ConversationPage {
    public var items: [Conversation]
    public var more: Bool
}

public struct MessagePage {
    public var conv: String
    public var title: String
    public var source: String
    public var more: Bool
    public var items: [ChatMessage]
}

// MARK: Brain, laptop, unlock, notices

public struct BrainGroup: Equatable {
    public var id: String
    public var name: String
    public var count: Int

    public init?(json: [String: Any]) {
        guard let id = JSON.idString(json["id"]) else { return nil }
        self.id = id
        self.name = JSON.string(json["name"]) ?? id
        self.count = JSON.int(json["count"]) ?? 0
    }
}

public struct BrainItem: Equatable {
    public var group: String?
    public var text: String
    public var sub: String?

    public init?(json: [String: Any]) {
        guard let text = JSON.string(json["text"]) else { return nil }
        self.group = JSON.string(json["group"])
        self.text = text
        self.sub = JSON.string(json["sub"])
    }
}

public struct LaptopInfo: Equatable {
    public var batteryPercent: Int?
    public var charging: Bool
    public var locked: Bool

    public init(json: [String: Any]) {
        if let b = JSON.dict(json["battery"]) {
            self.batteryPercent = JSON.int(b["percent"])
            self.charging = JSON.bool(b["charging"]) ?? false
        } else {
            self.batteryPercent = nil
            self.charging = false
        }
        self.locked = JSON.bool(json["locked"]) ?? false
    }
}

public struct UnlockStatus: Equatable {
    public var installed: Bool
    public var locked: Bool
    public var passkey: Bool
    public var pinSet: Bool
    public var away: Bool
    public var why: String
    public var canUnlock: Bool
    public var wait: Double
    public var whyText: String
    public var keyInstalled: Bool
    public var disabled: Bool
    public var deviceKeys: [String]

    /// Accepts the whole reply ({"ok":true,"unlock":{...}}) or the inner object.
    public init(json: [String: Any]) {
        let u = JSON.dict(json["unlock"]) ?? json
        self.installed = JSON.bool(u["installed"]) ?? false
        self.locked = JSON.bool(u["locked"]) ?? false
        self.passkey = JSON.bool(u["passkey"]) ?? false
        self.pinSet = JSON.bool(u["pin_set"]) ?? false
        self.away = JSON.bool(u["away"]) ?? false
        self.why = JSON.string(u["why"]) ?? ""
        self.canUnlock = JSON.bool(u["can_unlock"]) ?? false
        self.wait = JSON.double(u["wait"]) ?? 0
        self.whyText = JSON.string(u["why_text"]) ?? ""
        self.keyInstalled = JSON.bool(u["key_installed"]) ?? false
        self.disabled = JSON.bool(u["disabled"]) ?? false
        self.deviceKeys = JSON.strings(u["device_keys"])
    }
}

public struct DeviceKeyChallenge: Equatable {
    public var challenge: String
    public var rpId: String
    public var expiresIn: Double

    public init?(json: [String: Any]) {
        guard let c = JSON.string(json["challenge"]), let r = JSON.string(json["rp_id"]) else { return nil }
        self.challenge = c
        self.rpId = r
        self.expiresIn = JSON.double(json["expires_in"]) ?? 120
    }
}

/// phone.notice: what the laptop would have pushed.
public struct Notice {
    public var title: String
    public var body: String
    public var tab: String
    public var tag: String
    public var session: String?
    public var at: Double?
    public var conv: String?
    public var loud: Bool
    public var event: String
    public var ref: [String: Any]

    public init(json: [String: Any]) {
        self.title = JSON.string(json["title"]) ?? ""
        self.body = JSON.string(json["body"]) ?? ""
        self.tab = JSON.string(json["tab"]) ?? ""
        self.tag = JSON.string(json["tag"]) ?? ""
        self.session = JSON.idString(json["session"])
        self.at = JSON.double(json["at"])
        self.conv = JSON.idString(json["conv"])
        self.loud = JSON.bool(json["loud"]) ?? false
        self.event = JSON.string(json["event"]) ?? ""
        self.ref = JSON.dict(json["ref"]) ?? [:]
    }
}
