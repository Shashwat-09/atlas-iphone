import Foundation

/// What the Agents screen reads from the laptop: past sessions (agent.sessions.all) and one session's steps
/// (agent.history). Same shapes as apps/island/src/phone/agentHistory.ts.

public enum StepKind: String, Equatable {
    case prompt, read, edit, search, command, failed, ask, decision, sent, done, tool
}

public struct AgentStep: Equatable {
    public var id: Int
    public var sessionId: String
    public var agent: String
    public var kind: StepKind
    public var title: String
    public var detail: String?
    public var at: Double

    public init?(json: [String: Any]) {
        guard let id = JSON.int(json["id"]) else { return nil }
        self.id = id
        self.sessionId = JSON.idString(json["session_id"]) ?? ""
        self.agent = JSON.string(json["agent"]) ?? ""
        self.kind = StepKind(rawValue: JSON.string(json["kind"]) ?? "") ?? .tool
        self.title = JSON.string(json["title"]) ?? ""
        self.detail = JSON.string(json["detail"])
        self.at = JSON.double(json["at"]) ?? 0
    }
}

public struct HistorySession: Equatable {
    public var id: String
    public var agent: String
    public var project: String
    public var status: String

    public init(json: [String: Any]) {
        self.id = JSON.idString(json["id"]) ?? ""
        self.agent = JSON.string(json["agent"]) ?? ""
        self.project = JSON.string(json["project"]) ?? ""
        self.status = JSON.string(json["status"]) ?? "ended"
    }
}

public struct HistoryPage: Equatable {
    public var session: HistorySession
    public var steps: [AgentStep]   // oldest first
    public var more: Bool           // older steps exist: ask again with before = steps[0].at

    public init(json: [String: Any]) {
        self.session = HistorySession(json: JSON.dict(json["session"]) ?? [:])
        self.steps = JSON.dicts(json["steps"]).compactMap { AgentStep(json: $0) }
        self.more = JSON.bool(json["more"]) ?? false
    }
}

public struct PastSession: Equatable {
    public var sessionId: String
    public var agent: String
    public var project: String
    public var lastAt: Double
    public var steps: Int
    public var firstPrompt: String?
    public var lastKind: String?
    public var lastTitle: String?
    public var status: String

    public init?(json: [String: Any]) {
        guard let id = JSON.idString(json["session_id"]) else { return nil }
        self.sessionId = id
        self.agent = JSON.string(json["agent"]) ?? ""
        self.project = JSON.string(json["project"]) ?? ""
        self.lastAt = JSON.double(json["last_at"]) ?? 0
        self.steps = JSON.int(json["steps"]) ?? 0
        self.firstPrompt = JSON.string(json["first_prompt"])
        self.lastKind = JSON.string(json["last_kind"])
        self.lastTitle = JSON.string(json["last_title"])
        self.status = JSON.string(json["status"]) ?? "ended"
    }
}

public struct PastSessionsPage: Equatable {
    public var sessions: [PastSession]
    public var more: Bool

    public init(json: [String: Any]) {
        self.sessions = JSON.dicts(json["sessions"]).compactMap { PastSession(json: $0) }
        self.more = JSON.bool(json["more"]) ?? false
    }
}

public enum HistoryFilter: String, CaseIterable {
    case all = ""
    case messages, files, commands

    public var label: String {
        switch self {
        case .all: return "All"
        case .messages: return "Messages"
        case .files: return "Files"
        case .commands: return "Commands"
        }
    }
}

extension AtlasAPI {
    /// The newest steps of a session, or the page before `before` (seconds).
    public static func agentHistory(_ link: PhoneLink, id: String, before: Double? = nil,
                                    filter: HistoryFilter = .all) async throws -> HistoryPage {
        var p: [String: Any] = ["session_id": id, "filter": filter.rawValue]
        if let b = before { p["before"] = b }
        return HistoryPage(json: try await link.request("agent.history", p, timeout: 30))
    }

    /// Every session with a history, newest first, 40 at a time.
    public static func agentSessions(_ link: PhoneLink, search: String = "", before: Double? = nil) async throws -> PastSessionsPage {
        var p: [String: Any] = ["search": search]
        if let b = before { p["before"] = b }
        return PastSessionsPage(json: try await link.request("agent.sessions.all", p, timeout: 30))
    }

    /// Sends a message to a running Claude Code session. Returns the laptop's words ("Sent", ...).
    public static func agentMessage(_ link: PhoneLink, id: String, text: String) async throws -> String {
        let r = try await link.request("agent.message", ["session_id": id, "text": text], timeout: 30)
        if let e = r["error"] as? String { throw AtlasError.laptop(e) }
        return JSON.string(r["message"]) ?? "Sent"
    }
}
