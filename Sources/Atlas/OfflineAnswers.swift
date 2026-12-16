import Foundation
import Observation
import AtlasKit

enum OfflineAnswerError: Error {
    case noKey
    case capReached
    case failed(OfflineClaude.Failure)
}

/// Chat answers from the Claude API while the laptop can't be reached (see AtlasKit.OfflineClaude). The key is in
/// the Keychain (KeychainStore); the model, limit and prices, and the phone's spend and chats waiting for the laptop,
/// are small files in Application Support. When the laptop is back: ask for the key again (at most every 6 hours),
/// then send what the phone spent and the chats it answered.
@MainActor @Observable
final class OfflineAnswers {
    static let shared = OfflineAnswers()

    private(set) var hasKey = false
    private(set) var config: OfflineClaudeConfig?
    @ObservationIgnored private var ledger = OfflineLedger()
    @ObservationIgnored private var syncing = false

    private static let queue = DispatchQueue(label: "atlas.offline-claude", qos: .utility)

    /// True when a typed question can be answered without the laptop.
    var canAnswer: Bool { hasKey && config != nil }

    private init() {
        hasKey = KeychainStore.hasKey
        config = OfflineAnswers.loadConfig()
        ledger = OfflineAnswers.loadLedger()
    }

    func capReached(now: Date = Date()) -> Bool {
        guard let c = config else { return true }
        return OfflineClaude.capReached(c, ledger, today: OfflineClaude.day(now))
    }

    // MARK: Answering

    /// Streams the answer from the Claude API; `onText` gets each new piece as it comes. Returns the whole text.
    /// What was spent, and the exchange, are kept for the laptop even when the answer stops part way.
    func answer(question: String, history: [(user: String, atlas: String)], cache: OfflineCache,
                onText: (String) -> Void) async throws -> String {
        guard let key = KeychainStore.read(), let cfg = config else {
            hasKey = KeychainStore.hasKey
            throw OfflineAnswerError.noKey
        }
        let started = Date()
        if capReached(now: started) { throw OfflineAnswerError.capReached }
        let system = OfflineClaude.systemPrompt(memory: OfflineClaude.memoryLines(cache))
        let body = OfflineClaude.body(model: cfg.model, system: system, history: history, question: question)
        guard let request = OfflineClaude.request(key: key, body: body) else {
            throw OfflineAnswerError.failed(.unreachable)
        }

        var stream = OfflineClaudeStream()
        defer { keep(stream, cfg: cfg, question: question, at: started) }

        let opened: (URLSession.AsyncBytes, URLResponse)
        do {
            opened = try await URLSession.shared.bytes(for: request)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw OfflineAnswerError.failed(.unreachable)
        }
        let (bytes, response) = opened
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if let f = OfflineClaude.failure(status: status) {
            if f == .badKey { forget() }
            throw OfflineAnswerError.failed(f)
        }
        do {
            reading: for try await line in bytes.lines {
                switch stream.feed(line) {
                case .some(.text(let piece)):
                    onText(piece)
                case .some(.done):
                    break reading
                case .some(.failed(_)):
                    throw OfflineAnswerError.failed(.unreachable)
                case .none:
                    break
                }
            }
        } catch let e as OfflineAnswerError {
            throw e
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw OfflineAnswerError.failed(.unreachable)
        }
        if Task.isCancelled { throw CancellationError() }
        if !stream.finished { throw OfflineAnswerError.failed(.unreachable) }
        return stream.text
    }

    /// Adds what one answer cost to today's spend, and the exchange to the chats for the laptop.
    private func keep(_ stream: OfflineClaudeStream, cfg: OfflineClaudeConfig, question: String, at: Date) {
        let day = OfflineClaude.day(at)
        ledger.add(usd: OfflineClaude.cost(stream.usage, cfg), day: day)
        if !stream.text.isEmpty {
            ledger.add(OfflineChat(at: at.timeIntervalSince1970, day: day, user: question, atlas: stream.text))
        }
        saveLedger()
    }

    // MARK: The laptop is back

    /// Called each time the link to the laptop comes up.
    func laptopBack(_ link: PhoneLink) async {
        if syncing { return }
        syncing = true
        defer { syncing = false }

        let last = config.map { Date(timeIntervalSince1970: $0.fetchedAt) }
        if OfflineClaude.shouldRefreshKey(hasKey: hasKey, lastFetch: last),
           let reply = try? await AtlasAPI.offlineKey(link) {
            switch reply {
            case .key(let key, let cfg):
                if KeychainStore.save(key) {
                    hasKey = true
                    config = cfg
                    saveConfig()
                }
            case .forget:
                forget()
            case .unknown:
                break
            }
        }

        for report in ledger.reports() {
            guard let ok = try? await AtlasAPI.offlineReport(link, report), ok else { break }
            ledger.remove(report)
            if let c = config { config = c.absorbing(usd: report.usd, day: report.day) }
            saveLedger()
            saveConfig()
        }
    }

    /// Deletes the key (the laptop asked, or the API said it is wrong).
    func forget() {
        KeychainStore.delete()
        hasKey = false
    }

    /// Signing out: the key, the settings and the waiting chats all go.
    func clearAll() {
        forget()
        config = nil
        ledger = OfflineLedger()
        let urls = [OfflineAnswers.configURL, OfflineAnswers.ledgerURL].compactMap { $0 }
        OfflineAnswers.queue.async {
            for u in urls { try? FileManager.default.removeItem(at: u) }
        }
    }

    // MARK: Files (never the key)

    private static var folder: URL? {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("Atlas", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var configURL: URL? { folder?.appendingPathComponent("offline-claude.json") }
    private static var ledgerURL: URL? { folder?.appendingPathComponent("offline-chats.json") }

    private static func loadConfig() -> OfflineClaudeConfig? {
        guard let u = configURL, let d = try? Data(contentsOf: u) else { return nil }
        return OfflineClaudeConfig.decode(d)
    }

    private static func loadLedger() -> OfflineLedger {
        guard let u = ledgerURL, let d = try? Data(contentsOf: u), let l = OfflineLedger.decode(d) else {
            return OfflineLedger()
        }
        return l
    }

    private func saveConfig() {
        guard let u = OfflineAnswers.configURL else { return }
        guard let data = config?.encoded() else {
            OfflineAnswers.queue.async { try? FileManager.default.removeItem(at: u) }
            return
        }
        OfflineAnswers.write(data, to: u)
    }

    private func saveLedger() {
        guard let u = OfflineAnswers.ledgerURL, let data = ledger.encoded() else { return }
        OfflineAnswers.write(data, to: u)
    }

    private static func write(_ data: Data, to url: URL) {
        queue.async {
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}
