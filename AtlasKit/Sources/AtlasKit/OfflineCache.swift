import Foundation

/// What the phone keeps from the last time the laptop answered, so the app can open and show it while the laptop is off.
/// Pure data: the app writes `encoded()` to a file and reads it back with `decode`. Each section (home, today, save,
/// brain...) is the laptop's own JSON, saved with the time it was saved.
public struct OfflineCache {
    public struct Section {
        public var at: Double
        public var data: [String: Any]
    }

    public private(set) var sections: [String: Section] = [:]

    public init() {}

    public static let version = 1

    /// What the Home snapshot keeps: lists only. Clipboard text, open questions and what is playing are not kept on disk.
    static let homeKeys: Set<String> = [
        "version", "settings", "todos", "timers", "events", "notes", "agents", "shelf",
    ]

    public mutating func set(_ name: String, _ data: [String: Any], at: Date = Date()) {
        guard JSONSerialization.isValidJSONObject(data) else { return }
        sections[name] = Section(at: at.timeIntervalSince1970, data: data)
    }

    public func data(_ name: String) -> [String: Any]? { sections[name]?.data }

    public func savedAt(_ name: String) -> Date? {
        guard let s = sections[name] else { return nil }
        return Date(timeIntervalSince1970: s.at)
    }

    /// The newest section time: "what was saved at".
    public var savedAt: Date? {
        guard let t = sections.values.map({ $0.at }).max() else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    public var isEmpty: Bool { sections.isEmpty }

    /// The Home snapshot to keep, from a "hello" payload.
    public static func homeSnapshot(_ hello: [String: Any]) -> [String: Any] {
        return hello.filter { homeKeys.contains($0.key) }
    }

    /// The saved Home snapshot after a "notes.state" event (to-dos, notes, timers, events changed).
    public static func home(_ saved: [String: Any], after e: AtlasEvent) -> [String: Any] {
        guard e.type == "notes.state" else { return saved }
        var out = saved
        for k in ["notes", "todos", "timers", "events"] where e.payload[k] != nil { out[k] = e.payload[k] }
        return out
    }

    public mutating func remove(prefix: String) {
        for k in sections.keys where k.hasPrefix(prefix) { sections[k] = nil }
    }

    // MARK: File form

    public func encoded() -> Data? {
        var secs: [String: Any] = [:]
        for (k, s) in sections { secs[k] = ["at": s.at, "data": s.data] }
        let root: [String: Any] = ["v": OfflineCache.version, "sections": secs]
        guard JSONSerialization.isValidJSONObject(root) else { return nil }
        return try? JSONSerialization.data(withJSONObject: root)
    }

    /// nil when the file is not ours (wrong shape or a newer version): the app then starts empty.
    public static func decode(_ data: Data) -> OfflineCache? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              JSON.int(root["v"]) == version,
              let secs = root["sections"] as? [String: Any] else { return nil }
        var c = OfflineCache()
        for (k, v) in secs {
            guard let d = v as? [String: Any], let at = JSON.double(d["at"]), let payload = d["data"] as? [String: Any]
            else { continue }
            c.sections[k] = Section(at: at, data: payload)
        }
        return c
    }

    // MARK: The line at the top

    /// "Laptop is off — showing what was saved at 3:42 PM" (today), or with the day when older.
    public static func savedLine(savedAt: Date?, now: Date = Date(), calendar: Calendar = .current,
                                 locale: Locale = .current) -> String {
        guard let at = savedAt else { return "Laptop is off. Nothing is saved on this phone yet." }
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        let when: String
        if calendar.isDate(at, inSameDayAs: now) {
            f.setLocalizedDateFormatFromTemplate("jmm")
            when = f.string(from: at)
        } else {
            f.setLocalizedDateFormatFromTemplate("d MMM jmm")
            when = f.string(from: at)
        }
        return "Laptop is off \u{2014} showing what was saved at \(when)"
    }
}
