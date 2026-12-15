import Foundation

/// One thing Atlas saved by itself from a chat (a dated summary or a lasting fact).
public struct LearnedItem: Equatable {
    public var text: String
    public var kind: String      // "summary" or "fact"
    public var label: String
    public var at: Double        // unix seconds
    public var today: Bool

    public init(text: String, kind: String, label: String, at: Double, today: Bool) {
        self.text = text
        self.kind = kind
        self.label = label
        self.at = at
        self.today = today
    }

    public init?(json: [String: Any]) {
        guard let text = JSON.string(json["text"]), !text.isEmpty else { return nil }
        self.text = text
        self.kind = JSON.string(json["kind"]) ?? "fact"
        self.label = JSON.string(json["label"]) ?? ""
        self.at = JSON.double(json["at"]) ?? 0
        self.today = JSON.bool(json["today"]) ?? false
    }

    /// The small caption under the text: "Chat" for a summary, else "Fact" or its label.
    public var caption: String {
        if kind == "summary" { return "Chat" }
        return label.isEmpty ? "Fact" : label
    }

    /// Reads the laptop's {"items": [...]} reply, newest first as sent.
    public static func list(_ raw: [String: Any]) -> [LearnedItem] {
        return JSON.dicts(raw["items"]).compactMap { LearnedItem(json: $0) }
    }
}

/// The list split into today and the rest, order kept.
public struct LearnedGroups: Equatable {
    public var today: [LearnedItem]
    public var earlier: [LearnedItem]

    public init(_ items: [LearnedItem]) {
        self.today = items.filter { $0.today }
        self.earlier = items.filter { !$0.today }
    }

    public var isEmpty: Bool { today.isEmpty && earlier.isEmpty }
}
