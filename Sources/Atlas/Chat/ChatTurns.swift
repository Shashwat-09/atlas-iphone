import Foundation
import AtlasKit

/// One turn on the page: the question as a heading, the answer written below.
struct Turn: Identifiable {
    var key: String
    var question: String
    var answer: String = ""
    var tier: String?
    var sources: [ChatSource] = []
    /// Atlas is still writing this one.
    var streaming = false
    var step: String?
    var note: String?
    /// The ChatGPT limit is reached: "Manage usage" is shown under the note.
    var manageUsage = false
    /// When the question was asked (epoch seconds).
    var time: Double?

    var id: String { return key }
}

enum ChatTurns {
    static let maxText = 8000

    /// Pairs messages (any order) into turns, oldest first: each question with the answer that follows it. An answer
    /// with no question before it (or research and meeting notes) is a turn with an empty question.
    static func pair(_ items: [ChatMessage]) -> [Turn] {
        let sorted = items.sorted { a, b in
            if let x = Int(a.id), let y = Int(b.id), x != y { return x < y }
            return a.createdAt < b.createdAt
        }
        var out: [Turn] = []
        var pending: ChatMessage?
        for m in sorted {
            if m.role == "user" {
                if let q = pending { out.append(Turn(key: "m" + q.id, question: q.content, time: q.createdAt)) }
                pending = m
            } else {
                let q = pending
                pending = nil
                out.append(Turn(key: "m" + (q?.id ?? m.id) + "-" + m.id,
                                question: q?.content ?? "",
                                answer: m.content,
                                tier: m.tier.isEmpty ? nil : m.tier,
                                sources: m.sources,
                                time: q?.createdAt ?? m.createdAt))
            }
        }
        if let q = pending { out.append(Turn(key: "m" + q.id, question: q.content, time: q.createdAt)) }
        return out
    }

    /// Smallest message id, used as `before` to load earlier ones.
    static func oldestId(_ items: [ChatMessage]) -> Double? {
        let ids = items.compactMap { Int($0.id) }
        guard let m = ids.min() else { return nil }
        return Double(m)
    }

    static func stoppedLine(hasText: Bool) -> String {
        return hasText ? "Stopped here." : "Stopped."
    }

    static func clean(_ raw: String) -> String {
        return String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxText))
    }

    /// "Answered by Claude", "Answered on this laptop", or nothing.
    static func footer(tier: String?) -> String? {
        guard let t = tier, t != "error" else { return nil }
        let label = ChatLive.tierLabel(t)
        if label.isEmpty { return nil }
        if label == "On this laptop" { return "Answered on this laptop" }
        return "Answered by \(label)"
    }
}
