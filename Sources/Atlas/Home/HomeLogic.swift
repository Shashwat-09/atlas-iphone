import Foundation
import AtlasKit
import AtlasUI

/// One button on a "needs you" card: the choice sent to the laptop and the words on the button.
struct HomeChoice: Equatable {
    let choice: String
    let label: String
    let primary: Bool
}

/// Wording and small rules for Home, kept apart from the views.
enum HomeLogic {
    static func greeting(hour: Int) -> String {
        if hour >= 5 && hour <= 11 { return "Good morning" }
        if hour >= 12 && hour <= 16 { return "Good afternoon" }
        return "Good evening"
    }

    static func numberWord(_ n: Int) -> String {
        let words = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"]
        if n >= 0 && n < words.count { return words[n] }
        return String(n)
    }

    /// "Two things need you. 3 to-dos today."
    static func summary(needs: Int, todosToday: Int) -> String {
        var parts: [String] = []
        if needs == 1 {
            parts.append("One thing needs you.")
        } else if needs > 1 {
            parts.append("\(numberWord(needs)) things need you.")
        }
        if todosToday == 1 {
            parts.append("1 to-do today.")
        } else if todosToday > 1 {
            parts.append("\(todosToday) to-dos today.")
        }
        if parts.isEmpty { return "All clear for now." }
        return parts.joined(separator: " ")
    }

    static func clock(_ sec: Double) -> String {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f.string(from: Date(timeIntervalSince1970: sec))
    }

    static func shortDate(_ sec: Double) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return f.string(from: Date(timeIntervalSince1970: sec))
    }

    /// "Rings on this iPhone at 5:30 pm, even offline."
    static func ringsAt(dueAt: Double, now: Double) -> String {
        let cal = Calendar.current
        let due = Date(timeIntervalSince1970: dueAt)
        let today = Date(timeIntervalSince1970: now)
        let whenText: String
        if cal.isDate(due, inSameDayAs: today) {
            whenText = "at \(clock(dueAt))"
        } else if let tomorrow = cal.date(byAdding: .day, value: 1, to: today), cal.isDate(due, inSameDayAs: tomorrow) {
            whenText = "tomorrow at \(clock(dueAt))"
        } else {
            whenText = "on \(shortDate(dueAt)) at \(clock(dueAt))"
        }
        return "Rings on this iPhone \(whenText), even offline."
    }

    /// Small line under a to-do: "Overdue", a time, or a date.
    static func todoDetail(_ t: Todo, now: Double, overdue: Bool) -> String? {
        guard let due = t.dueAt else { return nil }
        if overdue { return "Overdue, \(clock(due))" }
        let cal = Calendar.current
        if cal.isDate(Date(timeIntervalSince1970: due), inSameDayAs: Date(timeIntervalSince1970: now)) { return clock(due) }
        return "\(shortDate(due)), \(clock(due))"
    }

    static func eyes(online: Bool, refreshing: Bool, needsYou: Bool, happy: Bool) -> EyesState {
        if !online { return .off }
        if needsYou { return .needsYou }
        if happy { return .happy }
        if refreshing { return .thinking }
        return .resting
    }

    /// The buttons for a confirm. Reply cards say Send / Don't send; the others use the card's own options.
    static func choices(for c: Confirm) -> [HomeChoice] {
        if c.isReplySend {
            return [HomeChoice(choice: "send", label: "Send", primary: true),
                    HomeChoice(choice: "cancel", label: "Don't send", primary: false)]
        }
        var opts = c.options.map { $0.lowercased() }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if opts.isEmpty { opts = ["allow", "deny"] }
        var out: [HomeChoice] = []
        for (i, o) in opts.enumerated() {
            out.append(HomeChoice(choice: o, label: plain(o), primary: i == 0))
        }
        return out
    }

    static func plain(_ choice: String) -> String {
        switch choice {
        case "allow": return "Allow"
        case "deny": return "Don't allow"
        case "send": return "Send"
        case "cancel": return "Don't send"
        default:
            guard let first = choice.first else { return choice }
            return String(first).uppercased() + choice.dropFirst()
        }
    }

    /// The line shown after an answer.
    static func answered(_ choice: String) -> String {
        switch choice {
        case "send": return "Sent."
        case "cancel": return "Not sent."
        case "allow": return "Allowed."
        case "deny": return "Not allowed."
        default: return "Done."
        }
    }

    /// To-dos with a future due time, soonest first. These ring on the phone by themselves.
    static func reminders(_ todos: [Todo], now: Double) -> [Todo] {
        return todos.filter { !$0.done && ($0.dueAt ?? -1) >= now }.sorted { ($0.dueAt ?? 0) < ($1.dueAt ?? 0) }
    }

    static func runningTimers(_ timers: [AtlasTimer], now: Double) -> [AtlasTimer] {
        return timers.filter { $0.isRunning(now: now) }.sorted { $0.firesAt < $1.firesAt }
    }

    /// Index of the next calendar item: the first that has not ended (or not started when it has no end).
    static func nextIndex(_ items: [CalendarItem], now: Double) -> Int? {
        return items.firstIndex { ($0.endAt ?? $0.startAt) >= now }
    }

    /// The quiet row of small facts: weather, focus, streak.
    static func facts(_ t: Today?) -> String {
        guard let t = t else { return "" }
        var parts: [String] = []
        if let w = t.weather {
            var bits: [String] = []
            var now = "\(Int(w.tempC.rounded()))°"
            if !w.desc.isEmpty { now += " \(w.desc.lowercased())" }
            bits.append(now)
            if let hi = w.highC { bits.append("high \(Int(hi.rounded()))°") }
            if let rain = w.rainPct, rain >= 30 { bits.append("\(Int(rain.rounded()))% rain") }
            parts.append(bits.joined(separator: ", "))
        }
        if let f = t.focus { parts.append(f.name.isEmpty ? "Focus on" : "Focus: \(f.name)") }
        if let s = t.streak, s.days > 0 { parts.append(s.days == 1 ? "1-day streak" : "\(s.days)-day streak") }
        return parts.joined(separator: " · ")
    }

    /// The Office tile: "2 agents working, 1 needs you".
    static func officeLine(agents: [AgentSession], needs: Int) -> String {
        let working = agents.filter { $0.status == "working" }.count
        var parts: [String] = []
        if working == 1 { parts.append("1 agent working") } else if working > 1 { parts.append("\(working) agents working") }
        if needs > 0 { parts.append("\(needs) needs you") }
        return parts.isEmpty ? "Nothing running" : parts.joined(separator: ", ")
    }

    /// When "Tomorrow" moves a to-do: the same clock time tomorrow, or nil (the laptop then uses 9 am tomorrow).
    static func tomorrowDue(_ t: Todo, now: Double) -> Double? {
        guard let due = t.dueAt, due >= now else { return nil }
        guard Calendar.current.isDate(Date(timeIntervalSince1970: due), inSameDayAs: Date(timeIntervalSince1970: now)) else { return nil }
        guard let d = Calendar.current.date(byAdding: .day, value: 1, to: Date(timeIntervalSince1970: due)) else { return nil }
        return d.timeIntervalSince1970
    }
}
