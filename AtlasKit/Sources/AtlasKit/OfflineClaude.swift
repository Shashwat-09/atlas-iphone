import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Answering chat on the phone with the Claude API while the laptop can't be reached (pure logic; the app holds the
/// key in the Keychain and does the network call). The laptop hands over a key with a model, a daily limit and prices
/// (`phone.claude.offline_key`); the phone keeps what it spent and the chats, and sends them back when the laptop
/// returns (`phone.claude.offline_report`).
public enum OfflineClaude {
    public static let apiURL = URL(string: "https://api.anthropic.com/v1/messages")!
    public static let apiVersion = "2023-06-01"
    public static let maxTokens = 1024
    public static let maxTurns = 10
    public static let maxMemoryLines = 30
    /// The key is asked for again after this long (or when none is stored).
    public static let refreshAfter: TimeInterval = 6 * 3600

    public static let footerLine = "Laptop is off \u{2014} answered with the Claude API"
    public static let capLine = "Today's API limit is reached. Atlas will answer when your laptop is back."
    public static let badKeyLine = "The API key didn't work. Atlas will answer when your laptop is back."
    public static let unreachableLine = "Couldn't reach Claude right now."

    // MARK: The key

    /// What the laptop said to `phone.claude.offline_key`.
    public enum KeyReply: Equatable {
        /// A key with its settings. The key goes to the Keychain only.
        case key(String, OfflineClaudeConfig)
        /// The laptop wants the phone to delete its key.
        case forget
        /// Anything else (an older laptop, an error): change nothing.
        case unknown
    }

    public static func keyReply(_ raw: [String: Any], now: Date = Date()) -> KeyReply {
        if JSON.bool(raw["ok"]) == true,
           let key = JSON.string(raw["key"]), !key.isEmpty,
           let model = JSON.string(raw["model"]), !model.isEmpty,
           let cap = JSON.double(raw["cap_usd"]),
           let pin = JSON.double(raw["price_in_per_mtok"]),
           let pout = JSON.double(raw["price_out_per_mtok"]) {
            let cfg = OfflineClaudeConfig(model: model, capUsd: cap,
                                          spentTodayUsd: JSON.double(raw["spent_today_usd"]) ?? 0,
                                          day: JSON.string(raw["day"]) ?? "",
                                          priceInPerMTok: pin, priceOutPerMTok: pout,
                                          fetchedAt: now.timeIntervalSince1970)
            return .key(key, cfg)
        }
        if JSON.bool(raw["ok"]) == false && JSON.bool(raw["forget"]) == true { return .forget }
        return .unknown
    }

    /// True when the phone should ask the laptop for the key now (right after it connected).
    public static func shouldRefreshKey(hasKey: Bool, lastFetch: Date?, now: Date = Date()) -> Bool {
        guard hasKey, let last = lastFetch else { return true }
        let age = now.timeIntervalSince(last)
        return age >= refreshAfter || age < 0
    }

    // MARK: Days

    /// "YYYY-MM-DD" for the local day of `date`.
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: Cost and the daily limit

    public static func cost(_ usage: OfflineClaudeUsage, _ cfg: OfflineClaudeConfig) -> Double {
        return Double(usage.inputTokens) * cfg.priceInPerMTok / 1e6
            + Double(usage.outputTokens) * cfg.priceOutPerMTok / 1e6
    }

    /// What was spent today: the laptop's figure (only when it is for today) plus the phone's own.
    public static func spentToday(_ cfg: OfflineClaudeConfig, _ ledger: OfflineLedger, today: String) -> Double {
        let laptop = cfg.day == today ? cfg.spentTodayUsd : 0
        return laptop + ledger.spent(today)
    }

    /// True when no request may be made today.
    public static func capReached(_ cfg: OfflineClaudeConfig, _ ledger: OfflineLedger, today: String) -> Bool {
        return spentToday(cfg, ledger, today: today) >= cfg.capUsd
    }

    // MARK: Memory and the request

    /// Up to 30 things the phone knows about the user from what it saved: the Learned items first, then the cached
    /// Brain items. Empty and repeated lines are skipped.
    public static func memoryLines(_ cache: OfflineCache, limit: Int = maxMemoryLines) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        func add(_ raw: String) {
            let t = raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty || out.count >= limit { return }
            let k = t.lowercased()
            if seen.contains(k) { return }
            seen.insert(k)
            out.append(String(t.prefix(300)))
        }
        if let l = cache.data("brain.learned") {
            for item in LearnedItem.list(l) { add(item.text) }
        }
        let groups = cache.sections.keys.filter { $0.hasPrefix("brain.items.") }.sorted()
        for g in groups {
            guard let d = cache.data(g) else { continue }
            for row in JSON.dicts(d["items"]) {
                if let t = JSON.string(row["text"]) { add(t) }
            }
        }
        return out
    }

    public static func systemPrompt(memory: [String]) -> String {
        var s = "You are Atlas, the user's personal assistant. The user's laptop is off right now, so you are answering "
            + "from their phone. You can talk and answer questions, but you can't do anything on the laptop: no opening "
            + "apps or files, no reminders, messages or other actions. When the user asks you to do something like that, "
            + "say it will need the laptop and Atlas can do it when the laptop is back. Keep answers short and clear."
        let lines = Array(memory.prefix(maxMemoryLines))
        if !lines.isEmpty {
            s += "\n\nWhat you know about the user:\n" + lines.map { "- " + $0 }.joined(separator: "\n")
        }
        return s
    }

    /// The messages: the last 10 finished turns of this chat (question and answer), then the new question.
    /// Turns without a question or an answer are skipped so the roles keep taking turns.
    public static func messages(history: [(user: String, atlas: String)], question: String) -> [[String: Any]] {
        let done = history.filter {
            !$0.user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.atlas.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        var out: [[String: Any]] = []
        for t in done.suffix(maxTurns) {
            out.append(["role": "user", "content": t.user])
            out.append(["role": "assistant", "content": t.atlas])
        }
        out.append(["role": "user", "content": question])
        return out
    }

    public static func body(model: String, system: String, history: [(user: String, atlas: String)],
                            question: String) -> [String: Any] {
        return [
            "model": model,
            "max_tokens": maxTokens,
            "stream": true,
            "system": system,
            "messages": messages(history: history, question: question),
        ]
    }

    /// The POST to the Messages API. The key is only put in the header here; never print the request.
    public static func request(key: String, body: [String: Any]) -> URLRequest? {
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var r = URLRequest(url: apiURL)
        r.httpMethod = "POST"
        r.timeoutInterval = 60
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        r.setValue("text/event-stream", forHTTPHeaderField: "accept")
        r.httpBody = data
        return r
    }

    /// What an HTTP status means for the phone.
    public enum Failure: Equatable {
        case badKey
        case unreachable
    }

    public static func failure(status: Int) -> Failure? {
        if (200..<300).contains(status) { return nil }
        if status == 401 { return .badKey }
        return .unreachable
    }

    public static func line(_ f: Failure) -> String {
        switch f {
        case .badKey: return badKeyLine
        case .unreachable: return unreachableLine
        }
    }

    // MARK: The laptop messages

    public static func reportPayload(_ r: OfflineReport) -> [String: Any] {
        return [
            "day": r.day,
            "usd": r.usd,
            "chats": r.chats.map { c -> [String: Any] in
                var o: [String: Any] = ["at": c.at, "user": c.user, "atlas": c.atlas]
                if c.by == .chatgpt { o["by"] = OfflineBy.chatgpt.rawValue }
                return o
            },
        ]
    }
}

/// The non-secret settings that came with the key (kept in a small file; the key itself is in the Keychain).
public struct OfflineClaudeConfig: Equatable, Codable {
    public var model: String
    public var capUsd: Double
    /// What the laptop said was spent on `day`.
    public var spentTodayUsd: Double
    public var day: String
    public var priceInPerMTok: Double
    public var priceOutPerMTok: Double
    /// When the phone got the key (epoch seconds).
    public var fetchedAt: Double

    public init(model: String, capUsd: Double, spentTodayUsd: Double, day: String, priceInPerMTok: Double,
                priceOutPerMTok: Double, fetchedAt: Double) {
        self.model = model
        self.capUsd = capUsd
        self.spentTodayUsd = spentTodayUsd
        self.day = day
        self.priceInPerMTok = priceInPerMTok
        self.priceOutPerMTok = priceOutPerMTok
        self.fetchedAt = fetchedAt
    }

    /// After the laptop took a report: its spend now includes it, so the phone counts it here instead.
    public func absorbing(usd: Double, day d: String) -> OfflineClaudeConfig {
        var c = self
        if d == day {
            c.spentTodayUsd += usd
        } else if d > day {
            c.day = d
            c.spentTodayUsd = usd
        }
        return c
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    public static func decode(_ data: Data) -> OfflineClaudeConfig? {
        return try? JSONDecoder().decode(OfflineClaudeConfig.self, from: data)
    }
}

/// Token counts from the stream.
public struct OfflineClaudeUsage: Equatable {
    public var inputTokens: Int = 0
    public var outputTokens: Int = 0

    public init(inputTokens: Int = 0, outputTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }
}

/// Reads the Messages API stream one line at a time. Only `data:` lines matter; each one carries its own "type".
public struct OfflineClaudeStream {
    public enum Piece: Equatable {
        case text(String)
        case done
        case failed(String)
    }

    public private(set) var usage = OfflineClaudeUsage()
    public private(set) var text = ""
    public private(set) var finished = false

    public init() {}

    /// One line of the stream. Returns what it means for the reply, or nil for lines that change nothing visible.
    public mutating func feed(_ rawLine: String) -> Piece? {
        let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
        guard line.hasPrefix("data:") else { return nil }
        let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard let data = json.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = JSON.string(obj["type"]) else { return nil }
        switch type {
        case "message_start":
            if let u = JSON.dict(JSON.dict(obj["message"])?["usage"]) { take(u) }
            return nil
        case "content_block_delta":
            guard let d = JSON.dict(obj["delta"]), JSON.string(d["type"]) == "text_delta",
                  let t = JSON.string(d["text"]), !t.isEmpty else { return nil }
            text += t
            return .text(t)
        case "message_delta":
            if let u = JSON.dict(obj["usage"]) { take(u) }
            return nil
        case "message_stop":
            finished = true
            return .done
        case "error":
            let m = JSON.string(JSON.dict(obj["error"])?["message"]) ?? "error"
            return .failed(m)
        default:
            return nil
        }
    }

    /// message_start has the input count; message_delta has the output count so far (a running total).
    private mutating func take(_ u: [String: Any]) {
        if let i = JSON.int(u["input_tokens"]) {
            let extra = (JSON.int(u["cache_creation_input_tokens"]) ?? 0) + (JSON.int(u["cache_read_input_tokens"]) ?? 0)
            usage.inputTokens = max(usage.inputTokens, i + extra)
        }
        if let o = JSON.int(u["output_tokens"]) { usage.outputTokens = max(usage.outputTokens, o) }
    }
}

/// One exchange answered on the phone, waiting to be sent to the laptop.
public struct OfflineChat: Equatable, Codable {
    public var at: Double
    public var day: String
    public var user: String
    public var atlas: String
    /// Who answered; nil (also in files from before ChatGPT) means Claude.
    public var by: OfflineBy?

    public init(at: Double, day: String, user: String, atlas: String, by: OfflineBy? = nil) {
        self.at = at
        self.day = day
        self.user = user
        self.atlas = atlas
        self.by = by
    }
}

/// One `phone.claude.offline_report`: a day, what the phone spent that day, and that day's chats.
public struct OfflineReport: Equatable {
    public var day: String
    public var usd: Double
    public var chats: [OfflineChat]
}

/// What the phone spent per day and the chats not yet sent to the laptop (a small file, never the key).
public struct OfflineLedger: Equatable, Codable {
    public static let version = 1

    public var v: Int = OfflineLedger.version
    public private(set) var spend: [String: Double] = [:]
    public private(set) var chats: [OfflineChat] = []

    public init() {}

    public func spent(_ day: String) -> Double { spend[day] ?? 0 }

    public var isEmpty: Bool { spend.isEmpty && chats.isEmpty }

    public mutating func add(usd: Double, day: String) {
        guard usd > 0 else { return }
        spend[day, default: 0] += usd
    }

    public mutating func add(_ chat: OfflineChat) {
        chats.append(chat)
    }

    /// One report per day that has spend or chats, oldest day first.
    public func reports() -> [OfflineReport] {
        let days = Set(spend.keys).union(chats.map { $0.day }).sorted()
        return days.map { d in
            OfflineReport(day: d, usd: spent(d), chats: chats.filter { $0.day == d })
        }
    }

    /// After the laptop took a report: drop what it carried (anything added since stays).
    public mutating func remove(_ r: OfflineReport) {
        let left = spent(r.day) - r.usd
        spend[r.day] = left > 1e-12 ? left : nil
        for c in r.chats {
            if let i = chats.firstIndex(of: c) { chats.remove(at: i) }
        }
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    /// nil when the file is not ours.
    public static func decode(_ data: Data) -> OfflineLedger? {
        guard let l = try? JSONDecoder().decode(OfflineLedger.self, from: data), l.v == version else { return nil }
        return l
    }
}

extension AtlasAPI {
    /// `phone.claude.offline_key`: the key for answering while the laptop is off, or a request to forget it.
    public static func offlineKey(_ link: PhoneLink, now: Date = Date()) async throws -> OfflineClaude.KeyReply {
        let r = try await link.request("phone.claude.offline_key", [:], timeout: 20)
        return OfflineClaude.keyReply(r, now: now)
    }

    /// `phone.claude.offline_report`: true when the laptop took it.
    public static func offlineReport(_ link: PhoneLink, _ report: OfflineReport) async throws -> Bool {
        let r = try await link.request("phone.claude.offline_report", OfflineClaude.reportPayload(report), timeout: 20)
        return JSON.bool(r["ok"]) == true
    }
}
