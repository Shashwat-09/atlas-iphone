import Foundation

/// The to-do list as Home shows it (CONTRACT section 3).
public struct TodoGroups {
    public var overdue: [Todo] = []
    public var today: [Todo] = []
    public var later: [Todo] = []
    public var doneToday: [Todo] = []

    public init() {}

    public static func make(todos: [Todo], now: Date, calendar: Calendar) -> TodoGroups {
        let nowSec = now.timeIntervalSince1970
        let start = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let startSec = start.timeIntervalSince1970
        let tomorrowSec = tomorrow.timeIntervalSince1970
        var g = TodoGroups()
        for t in todos {
            if t.done {
                if let d = t.doneAt, d >= startSec, d < tomorrowSec { g.doneToday.append(t) }
                continue
            }
            guard let due = t.dueAt else {
                g.today.append(t)
                continue
            }
            if due < nowSec {
                g.overdue.append(t)
            } else if due < tomorrowSec {
                g.today.append(t)
            } else {
                g.later.append(t)
            }
        }
        g.overdue.sort { byDue($0, $1) }
        g.today.sort { byDue($0, $1) }
        g.later.sort { byDue($0, $1) }
        g.doneToday.sort { ($0.doneAt ?? 0) > ($1.doneAt ?? 0) }
        return g
    }

    /// `now` as epoch seconds (the laptop's own clock from phone.today).
    public static func make(todos: [Todo], now: Double, calendar: Calendar) -> TodoGroups {
        return make(todos: todos, now: Date(timeIntervalSince1970: now), calendar: calendar)
    }

    private static func byDue(_ a: Todo, _ b: Todo) -> Bool {
        let x = a.dueAt ?? Double.greatestFiniteMagnitude
        let y = b.dueAt ?? Double.greatestFiniteMagnitude
        if x != y { return x < y }
        return a.id < b.id
    }

    public var isEmpty: Bool {
        return overdue.isEmpty && today.isEmpty && later.isEmpty && doneToday.isEmpty
    }
}
