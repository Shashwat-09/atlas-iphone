import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The rules for reminders on the phone, ported from the Android app's alarm/Plan.kt. No Apple frameworks in here.
// Times are epoch milliseconds. iOS allows 64 pending notifications per app, so the phone keeps the soonest 60.

/// One upcoming Atlas reminder: an open to-do with a time.
public struct Reminder: Equatable {
    public var id: Int
    public var text: String
    public var dueMs: Int

    public init(id: Int, text: String, dueMs: Int) {
        self.id = id
        self.text = text
        self.dueMs = dueMs
    }
}

/// Something done on the phone that Atlas must learn: "done", or "snooze" until untilMs.
public struct ReminderChange: Equatable {
    public static let done = "done"
    public static let snooze = "snooze"

    public var id: Int
    public var action: String
    public var untilMs: Int
    public var atMs: Int
    public var sent: Bool

    public init(id: Int, action: String, untilMs: Int = 0, atMs: Int, sent: Bool = false) {
        self.id = id
        self.action = action
        self.untilMs = untilMs
        self.atMs = atMs
        self.sent = sent
    }
}

public struct RelayConfig: Equatable {
    public var url: String
    public var key: String
    public var deviceKey: String

    public init(url: String, key: String, deviceKey: String) {
        self.url = url
        self.key = key
        self.deviceKey = deviceKey
    }
}

public struct FetchedReminders: Equatable {
    public var nowMs: Int
    public var reminders: [Reminder]
    public var relay: RelayConfig?
}

/// A reminder that rang: for the time it was due and when it rang.
public struct Rang: Equatable {
    public var dueMs: Int
    public var atMs: Int

    public init(dueMs: Int, atMs: Int) {
        self.dueMs = dueMs
        self.atMs = atMs
    }
}

public struct ReminderDiff: Equatable {
    public var schedule: [Reminder]
    public var cancel: [Int]
    public var next: [Reminder]
}

public struct ReminderRestore: Equatable {
    public var ringNow: [Reminder]
    public var schedule: [Reminder]
    public var next: [Reminder]
}

public enum ReminderPlan {
    public static let horizonMs = 30 * 24 * 3600 * 1000
    /// iOS keeps 64 pending notifications per app; the phone uses the soonest 60 (Android keeps 200).
    public static let keep = 60
    public static let missedMs = 2 * 3600 * 1000
    public static let dupWindowMs = 5 * 60 * 1000
    public static let keepMs = 2 * 24 * 3600 * 1000
    public static let snoozeMs = 10 * 60 * 1000

    // MARK: parse

    /// The laptop's answer: {"ok":true,"now":<s>,"reminders":[{"id","text","due_at"}],"relay":{...}}. Nil when it isn't an object with ok true.
    public static func parse(_ json: String) -> FetchedReminders? {
        guard let root = MiniJSON.parseObject(json) else { return nil }
        guard case .bool(true)? = root["ok"] else { return nil }
        var nowMs = 0
        if case .number(let n)? = root["now"], n.isFinite, abs(n) <= 1e11 {
            nowMs = roundMs(n * 1000.0)
        }
        var list: [Reminder] = []
        if case .array(let arr)? = root["reminders"] {
            for item in arr {
                guard case .object(let o) = item else { continue }
                guard case .number(let idNum)? = o["id"] else { continue }
                if !idNum.isFinite || idNum < 1.0 || idNum != idNum.rounded(.down) || idNum >= 9.0e18 { continue }
                guard case .number(let dueSec)? = o["due_at"] else { continue }
                if !dueSec.isFinite || dueSec <= 0.0 || dueSec > 1e11 { continue }
                var text = ""
                if case .string(let s)? = o["text"] { text = s }
                text = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
                if text.count > 160 { text = String(text.prefix(160)) }
                if text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines).isEmpty { text = "Reminder" }
                list.append(Reminder(id: Int(idNum), text: text, dueMs: roundMs(dueSec * 1000.0)))
            }
        }
        var relay: RelayConfig?
        if case .object(let r)? = root["relay"] {
            if case .string(let url)? = r["url"], case .string(let key)? = r["key"], case .string(let dk)? = r["device_key"],
               !isBlank(url), !isBlank(key), !isBlank(dk) {
                relay = RelayConfig(url: url, key: key, deviceKey: dk)
            }
        }
        return FetchedReminders(nowMs: nowMs, reminders: list, relay: relay)
    }

    private static func roundMs(_ x: Double) -> Int {
        return Int((x + 0.5).rounded(.down))
    }

    private static func isBlank(_ s: String) -> Bool {
        return s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines).isEmpty
    }

    // MARK: changes

    /// The laptop's list with the phone's own changes on top. Done ids drop out; a future snooze moves the time.
    public static func withChanges(_ fresh: [Reminder], _ changes: [ReminderChange], nowMs: Int) -> [Reminder] {
        var done = Set<Int>()
        var snoozeUntil: [Int: Int] = [:]
        for c in changes {
            if c.action == ReminderChange.done { done.insert(c.id) }
            if c.action == ReminderChange.snooze && c.untilMs > nowMs { snoozeUntil[c.id] = c.untilMs }
        }
        var out: [Reminder] = []
        for r in fresh where !done.contains(r.id) {
            var x = r
            if let until = snoozeUntil[r.id] { x.dueMs = until }
            out.append(x)
        }
        return out
    }

    /// Which changes to keep after the laptop's list arrived.
    public static func keepChanges(_ changes: [ReminderChange], _ fresh: [Reminder], nowMs: Int) -> [ReminderChange] {
        return changes.filter { c in
            let tooOld = nowMs - c.atMs > keepMs
            let snoozeOver = c.action == ReminderChange.snooze && c.untilMs <= nowMs
            var confirmed = false
            if c.sent {
                if c.action == ReminderChange.done {
                    confirmed = !fresh.contains { $0.id == c.id }
                } else {
                    confirmed = !fresh.contains { $0.id == c.id } ||
                        fresh.contains { $0.id == c.id && $0.dueMs >= c.untilMs - 60_000 }
                }
            }
            return !(tooOld || snoozeOver || confirmed)
        }
    }

    /// Adds c: an earlier change for the same id is replaced, and c goes at the end.
    public static func addChange(_ changes: [ReminderChange], _ c: ReminderChange) -> [ReminderChange] {
        return changes.filter { $0.id != c.id } + [c]
    }

    /// The changes still to send, oldest first.
    public static func toSend(_ changes: [ReminderChange], nowMs: Int) -> [ReminderChange] {
        let open = changes.filter { !$0.sent && !($0.action == ReminderChange.snooze && $0.untilMs <= nowMs) }
        return open.enumerated().sorted { a, b in
            if a.element.atMs != b.element.atMs { return a.element.atMs < b.element.atMs }
            return a.offset < b.offset
        }.map { $0.element }
    }

    /// Minutes for a snooze sent now: ceil((untilMs - nowMs) / 60000), at least 1, at most 1440.
    public static func snoozeMinutes(_ c: ReminderChange, nowMs: Int) -> Int {
        let rem = c.untilMs - nowMs
        if rem <= 0 { return 1 }
        let minutes = (rem - 1) / 60_000 + 1
        return min(max(minutes, 1), 1440)
    }

    // MARK: reconcile / restore

    private static func byDueThenId(_ a: Reminder, _ b: Reminder) -> Bool {
        if a.dueMs != b.dueMs { return a.dueMs < b.dueMs }
        return a.id < b.id
    }

    /// Compares the alarms set now with the wanted list: what to set, what to cancel, and the list to keep.
    public static func reconcile(scheduled: [Reminder], wanted: [Reminder], nowMs: Int, rang: [Int: Rang]) -> ReminderDiff {
        let horizonEnd = nowMs + horizonMs
        let sorted = wanted
            .filter { $0.dueMs > nowMs && $0.dueMs <= horizonEnd && rang[$0.id]?.dueMs != $0.dueMs }
            .sorted { byDueThenId($0, $1) }
        var seen = Set<Int>()
        var next: [Reminder] = []
        for r in sorted where !seen.contains(r.id) {
            seen.insert(r.id)
            next.append(r)
        }
        if next.count > keep { next = Array(next.prefix(keep)) }
        var pairs = Set<String>()
        for s in scheduled { pairs.insert("\(s.id):\(s.dueMs)") }
        let schedule = next.filter { !pairs.contains("\($0.id):\($0.dueMs)") }
        let nextIds = Set(next.map { $0.id })
        var cancel: [Int] = []
        var cancelSeen = Set<Int>()
        for s in scheduled where !nextIds.contains(s.id) && !cancelSeen.contains(s.id) {
            cancelSeen.insert(s.id)
            cancel.append(s.id)
        }
        return ReminderDiff(schedule: schedule, cancel: cancel, next: next)
    }

    /// After a restart or a clock change, from the stored list.
    public static func restore(_ stored: [Reminder], nowMs: Int, rang: [Int: Rang]) -> ReminderRestore {
        let live = stored.filter { rang[$0.id]?.dueMs != $0.dueMs }
        let ringNow = live
            .filter { $0.dueMs <= nowMs && $0.dueMs >= nowMs - missedMs }
            .sorted { $0.dueMs < $1.dueMs }
        var schedule = live
            .filter { $0.dueMs > nowMs && $0.dueMs <= nowMs + horizonMs }
            .sorted { byDueThenId($0, $1) }
        if schedule.count > keep { schedule = Array(schedule.prefix(keep)) }
        return ReminderRestore(ringNow: ringNow, schedule: schedule, next: schedule)
    }

    // MARK: pushes

    /// Whether a reminder push is the same reminder this phone rings itself.
    public static func pushIsDuplicate(id: Int, nowMs: Int, scheduledDueMs: Int?, rang: Rang?) -> Bool {
        var alarmNear = false
        if let d = scheduledDueMs { alarmNear = abs(d - nowMs) <= dupWindowMs }
        var rangRecent = false
        if let r = rang {
            let ago = nowMs - r.atMs
            rangRecent = ago >= 0 && ago <= dupWindowMs
        }
        return alarmNear || rangRecent
    }

    /// The to-do id in a pushed notification's tag ("todo-<id>"; the last one wins). Nil when none, too big, or 0.
    public static func todoIdFromTag(_ tag: String?) -> Int? {
        guard let tag = tag else { return nil }
        let chars = Array(tag)
        let marker = Array("todo-")
        var lastDigits: String?
        var i = 0
        while i + marker.count <= chars.count {
            if Array(chars[i..<(i + marker.count)]) == marker {
                var j = i + marker.count
                var digits = ""
                while j < chars.count, chars[j] >= "0", chars[j] <= "9" {
                    digits.append(chars[j])
                    j += 1
                }
                if !digits.isEmpty {
                    lastDigits = digits
                    i = j
                    continue
                }
            }
            i += 1
        }
        guard let d = lastDigits, let id = Int(d) else { return nil }
        return id == 0 ? nil : id
    }

    /// Drops rang entries older than keepMs.
    public static func pruneRang(_ rang: [Int: Rang], nowMs: Int) -> [Int: Rang] {
        return rang.filter { nowMs - $0.value.atMs <= keepMs }
    }
}

// MARK: a strict little JSON reader (so true and 1 stay different, which JSONSerialization hides)

enum MiniValue {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([MiniValue])
    case object([String: MiniValue])
}

enum MiniJSON {
    static func parseObject(_ text: String) -> [String: MiniValue]? {
        var p = Parser(chars: Array(text.unicodeScalars))
        p.skipSpace()
        guard let v = p.value(), case .object(let o) = v else { return nil }
        p.skipSpace()
        if p.i != p.chars.count { return nil }
        return o
    }

    struct Parser {
        let chars: [Unicode.Scalar]
        var i = 0
        var depth = 0

        init(chars: [Unicode.Scalar]) { self.chars = chars }

        mutating func skipSpace() {
            while i < chars.count, chars[i] == " " || chars[i] == "\n" || chars[i] == "\t" || chars[i] == "\r" { i += 1 }
        }

        mutating func value() -> MiniValue? {
            skipSpace()
            guard i < chars.count else { return nil }
            depth += 1
            defer { depth -= 1 }
            if depth > 64 { return nil }
            let c = chars[i]
            if c == "{" { return object() }
            if c == "[" { return array() }
            if c == "\"" {
                guard let s = string() else { return nil }
                return .string(s)
            }
            if literal("true") { return .bool(true) }
            if literal("false") { return .bool(false) }
            if literal("null") { return .null }
            return number()
        }

        mutating func literal(_ word: String) -> Bool {
            let w = Array(word.unicodeScalars)
            if i + w.count <= chars.count && Array(chars[i..<(i + w.count)]) == w {
                i += w.count
                return true
            }
            return false
        }

        mutating func number() -> MiniValue? {
            let start = i
            while i < chars.count, "+-0123456789.eE".unicodeScalars.contains(chars[i]) { i += 1 }
            if start == i { return nil }
            let s = String(String.UnicodeScalarView(chars[start..<i]))
            guard let d = Double(s) else { return nil }
            return .number(d)
        }

        mutating func string() -> String? {
            guard i < chars.count, chars[i] == "\"" else { return nil }
            i += 1
            var out = String.UnicodeScalarView()
            while i < chars.count {
                let c = chars[i]
                if c == "\"" {
                    i += 1
                    return String(out)
                }
                if c == "\\" {
                    i += 1
                    guard i < chars.count else { return nil }
                    let e = chars[i]
                    switch e {
                    case "\"": out.append("\"")
                    case "\\": out.append("\\")
                    case "/": out.append("/")
                    case "b": out.append(Unicode.Scalar(UInt8(8)))
                    case "f": out.append(Unicode.Scalar(UInt8(12)))
                    case "n": out.append("\n")
                    case "r": out.append("\r")
                    case "t": out.append("\t")
                    case "u":
                        guard let first = hex4() else { return nil }
                        var code = first
                        if code >= 0xD800 && code < 0xDC00 {
                            // a surrogate pair: 😀
                            if i + 2 < chars.count, chars[i + 1] == "\\", chars[i + 2] == "u" {
                                i += 2
                                guard let second = hex4(), second >= 0xDC00, second < 0xE000 else { return nil }
                                code = 0x10000 + ((code - 0xD800) << 10) + (second - 0xDC00)
                            } else {
                                return nil
                            }
                        }
                        guard let u = Unicode.Scalar(code) else { return nil }
                        out.append(u)
                    default: return nil
                    }
                    i += 1
                    continue
                }
                out.append(c)
                i += 1
            }
            return nil
        }

        /// Reads 4 hex digits after the "u" (i is on the "u"); leaves i on the last digit.
        mutating func hex4() -> UInt32? {
            guard i + 4 < chars.count else { return nil }
            var v: UInt32 = 0
            for k in 1...4 {
                guard let d = Int(String(chars[i + k]), radix: 16) else { return nil }
                v = v * 16 + UInt32(d)
            }
            i += 4
            return v
        }

        mutating func array() -> MiniValue? {
            i += 1
            var out: [MiniValue] = []
            skipSpace()
            if i < chars.count, chars[i] == "]" {
                i += 1
                return .array(out)
            }
            while true {
                guard let v = value() else { return nil }
                out.append(v)
                skipSpace()
                guard i < chars.count else { return nil }
                if chars[i] == "," { i += 1; continue }
                if chars[i] == "]" { i += 1; return .array(out) }
                return nil
            }
        }

        mutating func object() -> MiniValue? {
            i += 1
            var out: [String: MiniValue] = [:]
            skipSpace()
            if i < chars.count, chars[i] == "}" {
                i += 1
                return .object(out)
            }
            while true {
                skipSpace()
                guard let k = string() else { return nil }
                skipSpace()
                guard i < chars.count, chars[i] == ":" else { return nil }
                i += 1
                guard let v = value() else { return nil }
                out[k] = v
                skipSpace()
                guard i < chars.count else { return nil }
                if chars[i] == "," { i += 1; continue }
                if chars[i] == "}" { i += 1; return .object(out) }
                return nil
            }
        }
    }
}

// MARK: the phone-app gateway (/api/android/*): X-Atlas-Key, no Origin

public struct PairResult: Equatable {
    public var key: String
    public var id: Int
    public var name: String
}

public struct PairingAPI {
    public let base: URL
    public let session: URLSession

    public init(base: URL, session: URLSession = .shared) {
        self.base = base
        self.session = session
    }

    private func request(_ path: String, key: String?, body: [String: Any]) -> URLRequest {
        var s = base.absoluteString
        while s.hasSuffix("/") { s.removeLast() }
        var req = URLRequest(url: URL(string: s + path) ?? base)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.httpShouldHandleCookies = false
        req.setValue("AtlasiOS/1", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let k = key { req.setValue(k, forHTTPHeaderField: "X-Atlas-Key") }
        req.httpBody = JSON.encode(body) ?? Data("{}".utf8)
        return req
    }

    private func post(_ path: String, key: String?, body: [String: Any]) async throws -> (Data, Int) {
        return try await HTTP.send(request(path, key: key, body: body), session: session)
    }

    private func fail(_ data: Data, _ code: Int) -> AtlasError {
        if let e = JSON.parse(data)?["error"] as? String { return AtlasError.laptop(e) }
        return AtlasError.http(code)
    }

    /// POST /api/android/pair {"code","model"} -> the key (shown once: keep it in the Keychain).
    public func pair(code: String, model: String) async throws -> PairResult {
        let (data, status) = try await post("/api/android/pair", key: nil, body: ["code": code, "model": String(model.prefix(32))])
        guard status >= 200 && status < 300, let o = JSON.parse(data), let key = o["key"] as? String else { throw fail(data, status) }
        return PairResult(key: key, id: JSON.int(o["id"]) ?? 0, name: JSON.string(o["name"]) ?? "")
    }

    /// POST /api/android/reminders {"want_relay":bool}.
    public func reminders(key: String, wantRelay: Bool = false) async throws -> FetchedReminders {
        let (data, status) = try await post("/api/android/reminders", key: key, body: ["want_relay": wantRelay])
        guard status >= 200 && status < 300 else { throw fail(data, status) }
        guard let text = String(data: data, encoding: .utf8), let f = ReminderPlan.parse(text) else { throw AtlasError.badReply }
        return f
    }

    /// POST /api/android/todo {"id","action":"done"|"snooze","minutes"?,"until"?}.
    public func todo(key: String, change: ReminderChange, nowMs: Int) async throws {
        var body: [String: Any] = ["id": change.id, "action": change.action]
        if change.action == ReminderChange.snooze {
            body["minutes"] = ReminderPlan.snoozeMinutes(change, nowMs: nowMs)
            if change.untilMs > 0 { body["until"] = Double(change.untilMs) / 1000.0 }
        }
        let (data, status) = try await post("/api/android/todo", key: key, body: body)
        guard status >= 200 && status < 300 else { throw fail(data, status) }
    }

    /// POST /api/android/check: does the laptop still know this key?
    public func check(key: String) async throws {
        let (data, status) = try await post("/api/android/check", key: key, body: [:])
        guard status >= 200 && status < 300 else { throw fail(data, status) }
    }
}
