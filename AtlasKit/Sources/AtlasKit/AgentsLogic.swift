import Foundation

/// Pure helpers for the Agents screen: names, wording, the history timeline and the day groups.
public enum AgentsLogic {
    public static func agentName(_ agent: String) -> String {
        switch agent {
        case "claude": return "Claude Code"
        case "codex": return "Codex"
        case "antigravity": return "Antigravity"
        default: return agent.isEmpty ? "Agent" : agent
        }
    }

    /// The short status word on a row.
    public static func statusLabel(_ status: String) -> String {
        switch status {
        case "idle": return "Idle"
        case "working": return "Working"
        case "waiting": return "Needs you"
        case "done": return "Done"
        case "ended": return "Ended"
        default: return status
        }
    }

    /// The status inside a sentence.
    public static func statusWords(_ status: String) -> String {
        switch status {
        case "working": return "working"
        case "waiting": return "needs you"
        case "idle": return "waiting for you"
        case "done": return "done"
        case "ended": return "ended"
        default: return status
        }
    }

    // MARK: Lists

    public static func rowLine(_ s: PastSession) -> String {
        let t = s.lastTitle ?? s.firstPrompt ?? ""
        if s.lastKind == "done" { return "Done: \(t)" + (s.steps > 3 ? ", \(s.steps) steps" : "") }
        if s.lastKind == "ask" { return "Asks: \(t)" }
        return t
    }

    public static func dayGroup(_ sec: Double, now: Date = Date(), calendar: Calendar = .current) -> String {
        let start = calendar.startOfDay(for: now)
        let t = Date(timeIntervalSince1970: sec)
        if t >= start { return "Today" }
        if let y = calendar.date(byAdding: .day, value: -1, to: start), t >= y { return "Yesterday" }
        if let w = calendar.date(byAdding: .day, value: -6, to: start), t >= w { return "This week" }
        return "Earlier"
    }

    public struct DayGroup: Equatable {
        public var name: String
        public var rows: [PastSession]
    }

    /// Sessions in groups by day, in the order they come (newest first).
    public static func grouped(_ rows: [PastSession], now: Date = Date(), calendar: Calendar = .current) -> [DayGroup] {
        var out: [DayGroup] = []
        for s in rows {
            let g = dayGroup(s.lastAt, now: now, calendar: calendar)
            if let i = out.firstIndex(where: { $0.name == g }) { out[i].rows.append(s) } else { out.append(DayGroup(name: g, rows: [s])) }
        }
        return out
    }

    /// "now", "5m", "3h", or a short date.
    public static func shortWhen(_ sec: Double, now: Date = Date()) -> String {
        let s = max(0, now.timeIntervalSince1970 - sec)
        if s < 45 { return "now" }
        if s < 3600 { return "\(Int((s / 60).rounded()))m" }
        if s < 12 * 3600 { return "\(Int((s / 3600).rounded()))h" }
        let f = DateFormatter()
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate(s < 6 * 86400 ? "EEE" : "d MMM")
        return f.string(from: Date(timeIntervalSince1970: sec))
    }

    // MARK: Timeline

    public struct Row: Equatable {
        public var key: String
        public var kind: StepKind
        public var at: Double
        public var title: String
        public var sub: String
        public var detail: String?
        public var mono: Bool
        var reads: [AgentStep]
    }

    private static func label(_ k: StepKind) -> String? {
        switch k {
        case .prompt: return "You asked"
        case .sent: return "You sent"
        case .done: return "Done"
        case .ask: return "Asked you"
        default: return nil
        }
    }

    static func fileOf(_ title: String) -> String {
        var t = title
        if t.hasPrefix("Helper: ") { t = String(t.dropFirst(8)) }
        for p in ["Read ", "Edit ", "Write "] where t.hasPrefix(p) { return String(t.dropFirst(p.count)) }
        return t
    }

    /// A step as something done: "Edited cache.ts" with "+9 -3", "Ran npm test".
    static func past(_ s: AgentStep) -> (String, String) {
        let helper = s.title.hasPrefix("Helper: ") ? "Helper: " : ""
        let t = String(s.title.dropFirst(helper.count))
        let body = (s.detail ?? "").components(separatedBy: "\n").dropFirst()
        if s.kind == .edit && t.hasPrefix("Edit ") {
            let plus = body.filter { $0.hasPrefix("+ ") }.count
            let minus = body.filter { $0.hasPrefix("- ") }.count
            return ("\(helper)Edited \(t.dropFirst(5))", (plus > 0 || minus > 0) ? "+\(plus) -\(minus)" : "")
        }
        if s.kind == .edit && t.hasPrefix("Write ") {
            let n = body.count
            return ("\(helper)Wrote \(t.dropFirst(6))", n > 0 ? "\(n) \(n == 1 ? "line" : "lines")" : "")
        }
        if s.kind == .command && t.hasPrefix("Run: ") { return ("\(helper)Ran \(t.dropFirst(5))", "") }
        if s.kind == .failed {
            var x = t
            if x.hasPrefix("Failed: ") { x = String(x.dropFirst(8)) }
            if x.hasPrefix("Helper: ") { x = String(x.dropFirst(8)) }
            if x.hasPrefix("Run: ") { return (helper + "Failed: " + x.dropFirst(5), "") }
            return (helper + t, "")
        }
        return (s.title, "")
    }

    /// Steps as timeline rows: reads in a row become one "Read N files" row.
    public static func rows(_ steps: [AgentStep]) -> [Row] {
        var out: [Row] = []
        for s in steps {
            if s.kind == .read, var last = out.last, last.kind == .read, !last.reads.isEmpty {
                last.reads.append(s)
                let n = last.reads.count
                last.title = "Read \(n) files"
                last.sub = "\(fileOf(last.reads[0].title)) and \(n - 1) more"
                last.detail = last.reads.map { fileOf($0.title) }.joined(separator: "\n")
                out[out.count - 1] = last
                continue
            }
            let title: String, sub: String
            if let l = label(s.kind) { title = l; sub = s.title } else { (title, sub) = past(s) }
            let mono = [StepKind.read, .edit, .command, .failed, .search].contains(s.kind)
            out.append(Row(key: String(s.id), kind: s.kind, at: s.at, title: title, sub: sub, detail: s.detail,
                           mono: mono, reads: s.kind == .read ? [s] : []))
        }
        return out
    }

    public static func canOpen(_ r: Row) -> Bool {
        guard let d = r.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty else { return false }
        return d != r.sub.trimmingCharacters(in: .whitespacesAndNewlines)
            && d != r.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "Today from 9:05 am. 12 min, 3 files changed, 2 commands".
    public static func summary(_ steps: [AgentStep], now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let first = steps.first?.at, let last = steps.last?.at else { return "" }
        let d = Date(timeIntervalSince1970: first)
        let day: String
        if calendar.isDate(d, inSameDayAs: now) { day = "Today" }
        else if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(d, inSameDayAs: y) { day = "Yesterday" }
        else {
            let f = DateFormatter()
            f.locale = Locale.current
            f.setLocalizedDateFormatFromTemplate("EEEE d MMM")
            day = f.string(from: d)
        }
        let tf = DateFormatter()
        tf.locale = Locale.current
        tf.timeStyle = .short
        tf.dateStyle = .none
        var head = "\(day) from \(tf.string(from: d).lowercased())"
        let mins = Int(((last - first) / 60).rounded())
        let files = Set(steps.filter { $0.kind == .edit }.map { fileOf($0.title) }).count
        let cmds = steps.filter { $0.kind == .command }.count
        var tail: [String] = []
        if mins >= 1 { tail.append("\(mins) min") }
        if files > 0 { tail.append("\(files) \(files == 1 ? "file" : "files") changed") }
        if cmds > 0 { tail.append("\(cmds) \(cmds == 1 ? "command" : "commands")") }
        if !tail.isEmpty { head += ". " + tail.joined(separator: ", ") }
        return head
    }

    /// Which kinds a filter shows (the laptop filters too; this keeps live steps in line).
    public static func matches(_ f: HistoryFilter, _ k: StepKind) -> Bool {
        switch f {
        case .all: return true
        case .messages: return [.prompt, .ask, .decision, .sent, .done].contains(k)
        case .files: return [.read, .edit, .search].contains(k)
        case .commands: return [.command, .failed].contains(k)
        }
    }

    /// The text of a chat bubble for a step, and whether it is from you.
    public static func bubble(_ s: AgentStep) -> (text: String, mine: Bool) {
        let mine = s.kind == .prompt || s.kind == .sent
        switch s.kind {
        case .done: return (s.detail ?? s.title, mine)
        case .ask: return (s.title, mine)
        default: return (s.detail ?? s.title, mine)
        }
    }

    /// Merges steps that arrived (a refresh) into the ones shown: new ids join, in time order.
    public static func merged(_ old: [AgentStep], _ new: [AgentStep]) -> [AgentStep] {
        var seen = Set(old.map { $0.id })
        var all = old
        for s in new where !seen.contains(s.id) { seen.insert(s.id); all.append(s) }
        return all.sorted { $0.at == $1.at ? $0.id < $1.id : $0.at < $1.at }
    }
}
