import Foundation

/// Who sits where in the Office and what each one is doing, from the same agent sessions the Agents screen
/// lists. Ported from apps/island/src/office/desks.ts. Times are seconds since 1970, passed in.

/// waiting: needs you. quiet: it stopped sending events without saying it was done.
/// helping is kept for parity with the web; the phone gets no helper list, so it is never chosen here.
public enum OfficeDeskState: String, Equatable {
    case waiting, working, helping, done, quiet, idle
}

public struct OfficeDesk: Equatable {
    public var agent: AgentSession
    public var state: OfficeDeskState
    /// Open requests from this session, oldest first.
    public var asks: [Permission]

    public var id: String { agent.id }
}

public struct OfficeFloor: Equatable {
    public var desks: [OfficeDesk]
    /// Sessions with nothing going on lately.
    public var resting: [OfficeDesk]
}

public struct OfficeCounts: Equatable {
    public var working: Int
    public var asking: Int
    public var done: Int
    public var quiet: Int
}

public enum OfficeLogic {
    /// A working session with no event for this long has probably stopped without saying so.
    static let workingFreshS = 3.0 * 60
    /// An unanswered question goes stale after this.
    static let waitingFreshS = 15.0 * 60
    /// How long a finished session still counts as news.
    static let doneRecentS = 60.0
    /// Sessions this old are left out.
    public static let listMaxAgeS = 24.0 * 3600
    /// A session with nothing going on leaves its desk after this long.
    public static let deskKeepS = 10.0 * 60

    enum Freshness { case waiting, working, quiet, doneRecent, done, idle }

    static func freshness(_ a: AgentSession, now: Double) -> Freshness {
        let age = now - a.lastEventAt
        switch a.status {
        case "waiting": return age <= waitingFreshS ? .waiting : .quiet
        case "working": return age <= workingFreshS ? .working : .quiet
        case "done": return age <= doneRecentS ? .doneRecent : .done
        default: return .idle
        }
    }

    public static func deskFor(_ a: AgentSession, permissions: [Permission], now: Double) -> OfficeDesk {
        let asks = permissions.filter { $0.sessionId == a.id }
        let state: OfficeDeskState
        let fresh = freshness(a, now: now)
        if !asks.isEmpty || fresh == .waiting { state = .waiting }
        else {
            switch fresh {
            case .working: state = .working
            case .done, .doneRecent: state = .done
            case .quiet: state = .quiet
            default: state = .idle
            }
        }
        return OfficeDesk(agent: a, state: state, asks: asks)
    }

    public static let stateLabel: [OfficeDeskState: String] = [
        .waiting: "Needs you", .working: "Working", .helping: "Waiting on helpers",
        .done: "Done", .quiet: "Quiet", .idle: "Idle",
    ]

    /// What kind of step a tool is: picks what the monitor shows.
    public static func stepOf(_ tool: String) -> String {
        let terms: Set<String> = ["Bash", "PowerShell", "run_command", "shell", "BashOutput", "Monitor"]
        let codes: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit", "write_to_file", "replace_file_content",
                                  "multi_replace_file_content", "apply_patch"]
        let reads: Set<String> = ["Read", "view_file"]
        let finds: Set<String> = ["Grep", "Glob", "ToolSearch", "grep_search", "find_by_name"]
        if terms.contains(tool) { return "term" }
        if codes.contains(tool) { return "code" }
        if reads.contains(tool) { return "read" }
        if finds.contains(tool) { return "find" }
        if tool.hasPrefix("Web") { return "web" }
        if tool == "Agent" || tool == "Task" { return "team" }
        if tool.hasPrefix("Todo") || tool.hasPrefix("Task") { return "list" }
        if tool.hasPrefix("mcp__") { return "plug" }
        return "think"
    }

    /// What a desk's monitor shows. A session that has sent nothing for a while has a dark screen.
    public static func onScreen(_ d: OfficeDesk) -> OfficeScreen {
        switch d.state {
        case .waiting: return .wait
        case .helping: return .team
        case .working:
            let step = stepOf(d.agent.lastTool)
            if step == "find" { return .read }
            return OfficeScreen(rawValue: step) ?? .think
        case .done: return .done
        case .idle: return .idle
        case .quiet: return .off
        }
    }

    /// One line for what the session is doing, or asks for.
    public static func nowLine(_ d: OfficeDesk) -> String {
        if let own = d.asks.first { return own.summary }
        if d.agent.lastAction.isEmpty {
            if d.state == .idle { return "Ready" }
            return d.state == .done ? "Finished" : "Thinking"
        }
        return d.agent.lastAction
    }

    public static func deskName(_ d: OfficeDesk) -> String {
        d.agent.project.isEmpty ? AgentsLogic.agentName(d.agent.agent) : d.agent.project
    }

    public static func counts(_ f: OfficeFloor) -> OfficeCounts {
        func n(_ s: [OfficeDeskState]) -> Int { f.desks.filter { s.contains($0.state) }.count }
        return OfficeCounts(working: n([.working, .helping]), asking: n([.waiting]), done: n([.done]), quiet: n([.quiet, .idle]))
    }

    /// The one-line answer to "what's going on?", e.g. "2 working, 1 needs you".
    public static func summary(_ f: OfficeFloor) -> String {
        let c = counts(f)
        var parts: [String] = []
        if c.asking > 0 { parts.append("\(c.asking) \(c.asking == 1 ? "needs" : "need") you") }
        if c.working > 0 { parts.append("\(c.working) working") }
        if c.done > 0 { parts.append("\(c.done) done") }
        if !parts.isEmpty { return parts.joined(separator: ", ") }
        return f.desks.isEmpty ? "Nobody at work" : "All quiet"
    }
}

/// Seats stay put: a desk keeps its place however often its session sends events, so you can find an
/// agent by where it sits.
public final class OfficeSeating {
    private var seats: [String: Int] = [:]
    private var next = 0

    public init() {}

    public func arrange(agents: [AgentSession], permissions: [Permission], now: Double) -> OfficeFloor {
        let here = agents.filter { a in
            now - a.lastEventAt <= OfficeLogic.listMaxAgeS || permissions.contains { $0.sessionId == a.id }
        }
        let ids = Set(here.map { $0.id })
        for id in Array(seats.keys) where !ids.contains(id) { seats[id] = nil }
        var desks: [OfficeDesk] = []
        var resting: [OfficeDesk] = []
        for a in here {
            let d = OfficeLogic.deskFor(a, permissions: permissions, now: now)
            let busy = d.state == .waiting || d.state == .working || d.state == .helping
            if busy || now - a.lastEventAt <= OfficeLogic.deskKeepS {
                if seats[a.id] == nil {
                    seats[a.id] = next
                    next += 1
                }
                desks.append(d)
            } else {
                seats[a.id] = nil  // it takes a new desk when it comes back
                resting.append(d)
            }
        }
        desks.sort { (seats[$0.id] ?? 0) < (seats[$1.id] ?? 0) }
        resting.sort { $0.agent.lastEventAt > $1.agent.lastEventAt }
        return OfficeFloor(desks: desks, resting: resting)
    }
}
