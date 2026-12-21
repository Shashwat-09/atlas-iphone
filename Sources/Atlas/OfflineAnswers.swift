import Foundation
import Observation
import AtlasKit

/// Chat answers while the laptop can't be reached: from the owner's ChatGPT plan (ChatGPTAccount) or the Claude API
/// (see AtlasKit.OfflineClaude), as the setting "When the laptop is off" says. The Claude key is in the Keychain
/// (KeychainStore); the model, limit and prices, and the phone's spend and chats waiting for the laptop, are small
/// files in Application Support. When the laptop is back: ask for the key again (at most every 6 hours), then send
/// what the phone spent and the chats it answered. The ChatGPT sign-in is never sent to the laptop.
@MainActor @Observable
final class OfflineAnswers {
    static let shared = OfflineAnswers()

    private(set) var hasKey = false
    private(set) var config: OfflineClaudeConfig?
    /// "When the laptop is off"; nil while the owner hasn't chosen.
    private(set) var choice: OfflineChoice?
    @ObservationIgnored private var ledger = OfflineLedger()
    @ObservationIgnored private var syncing = false

    private static let queue = DispatchQueue(label: "atlas.offline-claude", qos: .utility)

    private static let choiceKey = "offline.choice"

    var claudeReady: Bool { hasKey && config != nil }

    /// Who is asked while the laptop is off, first to last.
    var order: [OfflineBy] {
        return OfflineChoice.order(choice, chatgpt: ChatGPTAccount.shared.standing.canAnswer, claude: claudeReady)
    }

    /// The setting's row with the tick.
    var shownChoice: OfflineChoice {
        return OfflineChoice.shown(choice, chatgpt: ChatGPTAccount.shared.standing.canAnswer, claude: claudeReady)
    }

    /// True when a typed question can be answered without the laptop.
    var canAnswer: Bool { !order.isEmpty }

    func choose(_ c: OfflineChoice) {
        choice = c
        UserDefaults.standard.set(c.rawValue, forKey: OfflineAnswers.choiceKey)
    }

    private init() {
        hasKey = KeychainStore.hasKey
        config = OfflineAnswers.loadConfig()
        ledger = OfflineAnswers.loadLedger()
        choice = OfflineChoice(rawValue: UserDefaults.standard.string(forKey: OfflineAnswers.choiceKey) ?? "")
    }

    func capReached(now: Date = Date()) -> Bool {
        guard let c = config else { return true }
        return OfflineClaude.capReached(c, ledger, today: OfflineClaude.day(now))
    }

    // MARK: Answering

    /// Asks ChatGPT and Claude in the setting's order until one answers; `onText` gets each new piece as it comes, and
    /// whose it is. The exchange, and what Claude cost, are kept for the laptop even when the answer stops part way.
    /// Throws only CancellationError (Stop).
    func answer(question: String, history: [(user: String, atlas: String)], cache: OfflineCache,
                onText: @escaping @MainActor (OfflineBy, String) -> Void) async throws -> OfflineResult {
        let system = OfflineClaude.systemPrompt(memory: OfflineClaude.memoryLines(cache))
        return try await OfflineAsk.run(order, ask: { by, piece in
            switch by {
            case .chatgpt:
                try await self.askChatGPT(question: question, history: history, system: system, onText: piece)
            case .claude:
                try await self.askClaude(question: question, history: history, system: system, onText: piece)
            }
        }, onText: onText)
    }

    private func askChatGPT(question: String, history: [(user: String, atlas: String)], system: String,
                            onText: @escaping @MainActor (String) -> Void) async throws {
        let account = ChatGPTAccount.shared
        let started = Date()
        var text = ""
        defer { keep(question: question, answer: text, by: .chatgpt, at: started) }
        do {
            _ = try await ChatGPTAnswers.ask(session: account.session, net: account.net, instructions: system,
                                             history: history, question: question) { piece in
                text += piece
                onText(piece)
            }
        } catch let f as ChatGPTFailure {
            throw OfflineTrouble(f)
        }
    }

    private func askClaude(question: String, history: [(user: String, atlas: String)], system: String,
                           onText: @escaping @MainActor (String) -> Void) async throws {
        guard let key = KeychainStore.read(), let cfg = config else {
            hasKey = KeychainStore.hasKey
            throw OfflineTrouble(by: .claude, line: ChatController.offlineLine)
        }
        let started = Date()
        if capReached(now: started) { throw OfflineTrouble(by: .claude, line: OfflineClaude.capLine) }
        let unreachable = OfflineTrouble(by: .claude, line: OfflineClaude.line(.unreachable))
        let body = OfflineClaude.body(model: cfg.model, system: system, history: history, question: question)
        guard let request = OfflineClaude.request(key: key, body: body) else { throw unreachable }

        var stream = OfflineClaudeStream()
        defer {
            ledger.add(usd: OfflineClaude.cost(stream.usage, cfg), day: OfflineClaude.day(started))
            keep(question: question, answer: stream.text, by: nil, at: started)
        }

        let opened: (URLSession.AsyncBytes, URLResponse)
        do {
            opened = try await URLSession.shared.bytes(for: request)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw unreachable
        }
        let (bytes, response) = opened
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if let f = OfflineClaude.failure(status: status) {
            if f == .badKey { forget() }
            throw OfflineTrouble(by: .claude, line: OfflineClaude.line(f))
        }
        do {
            reading: for try await line in bytes.lines {
                switch stream.feed(line) {
                case .some(.text(let piece)):
                    onText(piece)
                case .some(.done):
                    break reading
                case .some(.failed(_)):
                    throw unreachable
                case .none:
                    break
                }
            }
        } catch let t as OfflineTrouble {
            throw t
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw unreachable
        }
        if Task.isCancelled { throw CancellationError() }
        if !stream.finished { throw unreachable }
    }

    /// Adds the exchange to the chats for the laptop, and writes what is waiting. `by` is nil for Claude.
    private func keep(question: String, answer: String, by: OfflineBy?, at: Date) {
        if !answer.isEmpty {
            ledger.add(OfflineChat(at: at.timeIntervalSince1970, day: OfflineClaude.day(at), user: question,
                                   atlas: answer, by: by))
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

    /// Deletes the Claude key (the laptop asked, or the API said it is wrong).
    func forget() {
        KeychainStore.delete()
        hasKey = false
    }

    /// Signing out: the key, the ChatGPT sign-in, the settings and the waiting chats all go.
    func clearAll() {
        forget()
        ChatGPTAccount.shared.forget()
        choice = nil
        UserDefaults.standard.removeObject(forKey: OfflineAnswers.choiceKey)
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
