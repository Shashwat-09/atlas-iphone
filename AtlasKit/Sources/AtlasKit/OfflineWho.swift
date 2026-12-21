import Foundation

/// Who can answer on the phone while the laptop is off.
public enum OfflineBy: String, Codable, Equatable, Sendable {
    case chatgpt, claude

    public var name: String {
        switch self {
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude"
        }
    }

    /// The small line under an answer.
    public var footerLine: String {
        switch self {
        case .chatgpt: return ChatGPTAnswers.footerLine
        case .claude: return OfflineClaude.footerLine
        }
    }

    /// The line over the composer.
    public var composerLine: String {
        switch self {
        case .chatgpt: return "Using ChatGPT plan"
        case .claude: return "Laptop is off. Typed questions are answered with the Claude API."
        }
    }
}

/// The setting "When the laptop is off".
public enum OfflineChoice: String, CaseIterable, Equatable, Sendable, Identifiable {
    case chatgpt, claude, saved

    public var id: String { return rawValue }

    public var title: String {
        switch self {
        case .chatgpt: return "ChatGPT (your plan)"
        case .claude: return "Claude (API key)"
        case .saved: return "Only what's saved on this phone"
        }
    }

    /// Who is asked, first to last. Not chosen yet (nil): ChatGPT when signed in, else Claude when the phone has its
    /// key. The one not chosen stands in when the chosen one can't answer. Empty: only what is saved.
    public static func order(_ choice: OfflineChoice?, chatgpt: Bool, claude: Bool) -> [OfflineBy] {
        let wanted: [OfflineBy]
        switch choice {
        case .saved: return []
        case .claude: wanted = [.claude, .chatgpt]
        case .chatgpt, nil: wanted = [.chatgpt, .claude]
        }
        return wanted.filter { $0 == .chatgpt ? chatgpt : claude }
    }

    /// The row with the tick: the owner's choice, or what happens while nothing was chosen.
    public static func shown(_ choice: OfflineChoice?, chatgpt: Bool, claude: Bool) -> OfflineChoice {
        if let c = choice { return c }
        if chatgpt { return .chatgpt }
        return claude ? .claude : .saved
    }
}

/// One answerer couldn't answer: what to tell the owner.
public struct OfflineTrouble: Error, Equatable, Sendable {
    public var by: OfflineBy
    public var line: String
    /// Show "Manage usage" (ChatGPT's own page) beside the line.
    public var manageUsage: Bool

    public init(by: OfflineBy, line: String, manageUsage: Bool = false) {
        self.by = by
        self.line = line
        self.manageUsage = manageUsage
    }

    public init(_ f: ChatGPTFailure) {
        self.init(by: .chatgpt, line: f.line, manageUsage: f == .limit)
    }
}

/// How one question ended.
public struct OfflineResult: Equatable, Sendable {
    /// Who wrote the words on the page; nil when nobody answered.
    public var by: OfflineBy?
    /// What went wrong on the way, in order.
    public var troubles: [OfflineTrouble]
    /// The words stop before the end.
    public var cutOff: Bool

    public init(by: OfflineBy?, troubles: [OfflineTrouble] = [], cutOff: Bool = false) {
        self.by = by
        self.troubles = troubles
        self.cutOff = cutOff
    }

    public var manageUsage: Bool { return troubles.contains { $0.manageUsage } }

    /// Everything that went wrong, as one line; nil when nothing did.
    public var troubleLine: String? {
        return troubles.isEmpty ? nil : troubles.map { $0.line }.joined(separator: " ")
    }

    /// The small line under the answer: who answered, and before that what went wrong, as in
    /// "Your ChatGPT limit is reached. Claude answered."
    public var note: String? {
        guard let b = by, let went = troubleLine else { return by?.footerLine }
        if cutOff { return went + " " + b.footerLine }
        // Claude's lines end with "Atlas will answer when your laptop is back", which isn't so when ChatGPT just did.
        return went.replacingOccurrences(of: " Atlas will answer when your laptop is back.", with: "")
            + " " + b.name + " answered."
    }
}

public enum OfflineAsk {
    /// Asks each in turn until one answers. Once words have come, nobody else is asked: they stay, marked as cut off.
    /// `ask` throws OfflineTrouble when it can't answer. A CancellationError (Stop) goes straight through.
    @MainActor
    public static func run(_ order: [OfflineBy],
                           ask: @escaping @MainActor (OfflineBy, @escaping @MainActor (String) -> Void) async throws -> Void,
                           onText: @escaping @MainActor (OfflineBy, String) -> Void) async throws -> OfflineResult {
        var troubles: [OfflineTrouble] = []
        for by in order {
            let came = CameBox()
            do {
                try await ask(by) { piece in
                    came.any = true
                    onText(by, piece)
                }
                return OfflineResult(by: by, troubles: troubles)
            } catch let t as OfflineTrouble {
                // Stop can look like a broken connection.
                if Task.isCancelled { throw CancellationError() }
                troubles.append(t)
                if came.any { return OfflineResult(by: by, troubles: troubles, cutOff: true) }
            }
        }
        return OfflineResult(by: nil, troubles: troubles)
    }

    @MainActor
    private final class CameBox {
        var any = false
    }
}
