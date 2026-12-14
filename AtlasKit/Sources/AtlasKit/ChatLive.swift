import Foundation

/// The reply being written right now, built from assistant.* events (CONTRACT section 4).
public struct ChatLive {
    public var conv: String?
    public var rid: Int?
    public var thinking: Bool = false
    public var tier: String?
    public var step: String?
    public var text: String = ""
    public var done: Bool = false
    public var stopped: Bool = false
    public var sources: [ChatSource] = []

    public init(conv: String? = nil, rid: Int? = nil) {
        self.conv = conv
        self.rid = rid
    }

    public static func tierLabel(_ tier: String?) -> String {
        switch tier ?? "" {
        case "claude": return "Claude"
        case "chatgpt": return "ChatGPT"
        case "antigravity": return "Antigravity"
        case "local", "vision", "rules": return "On this laptop"
        case "free": return "Free AI"
        case "error": return "Error"
        default: return ""
        }
    }

    public var tierName: String { return ChatLive.tierLabel(tier) }

    /// Joins a new piece to the text: if neither side has whitespace at the join, a newline goes between.
    public static func join(_ text: String, _ piece: String) -> String {
        guard let last = text.unicodeScalars.last, let first = piece.unicodeScalars.first else { return text + piece }
        let ws = CharacterSet.whitespacesAndNewlines
        if ws.contains(last) || ws.contains(first) { return text + piece }
        return text + "\n" + piece
    }

    public static func stepLine(tool: String, detail: String?) -> String {
        let t = tool.lowercased().replacingOccurrences(of: "_", with: " ")
        if t == "web search" { return "Searching the web" }
        if let d = detail, !d.isEmpty { return d }
        return tool
    }

    public func applying(_ e: AtlasEvent) -> ChatLive {
        guard e.type.hasPrefix("assistant.") else { return self }
        let p = e.payload
        if let c = conv, let pc = JSON.idString(p["conv"]), pc != c { return self }
        if let r = rid, let pr = JSON.int(p["rid"]), pr != r { return self }
        var s = self
        switch e.type {
        case "assistant.thinking":
            if s.conv == nil { s.conv = JSON.idString(p["conv"]) }
            if s.rid == nil { s.rid = JSON.int(p["rid"]) }
            s.thinking = true
            s.tier = nil
            s.step = nil
            s.text = ""
            s.done = false
            s.stopped = false
            s.sources = []
        case "assistant.tier":
            s.tier = JSON.string(p["tier"])
        case "assistant.step":
            s.step = ChatLive.stepLine(tool: JSON.string(p["tool"]) ?? "", detail: JSON.string(p["detail"]))
        case "assistant.partial":
            let piece = JSON.string(p["text"]) ?? ""
            s.text = ChatLive.join(s.text, piece)
        case "assistant.reply":
            s.text = JSON.string(p["text"]) ?? s.text
            if let t = JSON.string(p["tier"]) { s.tier = t }
            s.sources = JSON.dicts(p["sources"]).map { ChatSource(json: $0) }
            s.thinking = false
            s.step = nil
            s.done = true
        case "assistant.stopped":
            s.thinking = false
            s.step = nil
            s.stopped = true
        default:
            break
        }
        return s
    }
}
