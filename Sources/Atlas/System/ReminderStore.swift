import Foundation
import AtlasKit
import AtlasUI

// What the phone remembers about reminders between launches: the laptop's last list, the phone's own Done/Snooze
// changes (kept until the laptop has them), and which reminders are set as system alarms. Nothing secret.
// Lives in the App Group defaults so the widget part can read the cache too.

struct StoredReminder: Codable, Equatable {
    var id: Int
    var text: String
    var dueMs: Int
}

struct StoredChange: Codable, Equatable {
    var id: Int
    var action: String
    var untilMs: Int
    var atMs: Int
    var sent: Bool
}

enum ReminderStore {
    static let freshKey = "reminders.fresh"
    static let changesKey = "reminders.changes"
    static let alarmsKey = "reminders.alarms"
    /// For the Live Activity builder: [{"id","text","due_at"}] with due_at in epoch seconds.
    static let cacheKey = "reminders.cache"
    /// Set in Settings: ring reminders like an alarm (AlarmKit, iOS 26).
    static let ringLikeAlarmKey = "reminders.ringLikeAlarm"

    static func nowMs() -> Int {
        return Int(Date().timeIntervalSince1970 * 1000.0)
    }

    static var ringLikeAlarm: Bool {
        return SharedStore.defaults.bool(forKey: ringLikeAlarmKey)
    }

    // MARK: the laptop's last list

    static var fresh: [Reminder] {
        get {
            guard let data = SharedStore.data(for: freshKey),
                  let list = try? JSONDecoder().decode([StoredReminder].self, from: data) else { return [] }
            return list.map { Reminder(id: $0.id, text: $0.text, dueMs: $0.dueMs) }
        }
        set {
            let list = newValue.map { StoredReminder(id: $0.id, text: $0.text, dueMs: $0.dueMs) }
            SharedStore.setData(try? JSONEncoder().encode(list), for: freshKey)
        }
    }

    // MARK: Done and Snooze made on the phone

    static var changes: [ReminderChange] {
        get {
            guard let data = SharedStore.data(for: changesKey),
                  let list = try? JSONDecoder().decode([StoredChange].self, from: data) else { return [] }
            return list.map { ReminderChange(id: $0.id, action: $0.action, untilMs: $0.untilMs, atMs: $0.atMs, sent: $0.sent) }
        }
        set {
            let list = newValue.map { StoredChange(id: $0.id, action: $0.action, untilMs: $0.untilMs, atMs: $0.atMs, sent: $0.sent) }
            SharedStore.setData(try? JSONEncoder().encode(list), for: changesKey)
        }
    }

    static func addChange(_ c: ReminderChange) {
        changes = ReminderPlan.addChange(changes, c)
    }

    static func markSent(_ c: ReminderChange) {
        changes = changes.map { x in
            var y = x
            if x.id == c.id && x.atMs == c.atMs { y.sent = true }
            return y
        }
    }

    // MARK: system alarms (reminder id -> due time in ms)

    static var alarms: [Int: Int] {
        get {
            guard let data = SharedStore.data(for: alarmsKey),
                  let map = try? JSONDecoder().decode([String: Int].self, from: data) else { return [:] }
            var out: [Int: Int] = [:]
            for (k, v) in map {
                if let id = Int(k) { out[id] = v }
            }
            return out
        }
        set {
            var map: [String: Int] = [:]
            for (k, v) in newValue { map[String(k)] = v }
            SharedStore.setData(try? JSONEncoder().encode(map), for: alarmsKey)
        }
    }

    // MARK: the cache for the Live Activity builder

    static func writeCache(_ list: [Reminder]) {
        var rows: [[String: Any]] = []
        for r in list {
            rows.append(["id": r.id, "text": r.text, "due_at": Double(r.dueMs) / 1000.0])
        }
        let data = try? JSONSerialization.data(withJSONObject: rows, options: [])
        SharedStore.setData(data, for: cacheKey)
    }

    static func clearAll() {
        SharedStore.setData(nil, for: freshKey)
        SharedStore.setData(nil, for: changesKey)
        SharedStore.setData(nil, for: cacheKey)
    }
}
