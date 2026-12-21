import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One model the ChatGPT account may use.
public struct ChatGPTModel: Codable, Equatable, Sendable, Identifiable {
    public var slug: String
    public var name: String
    public var id: String { return slug }

    public init(slug: String, name: String) {
        self.slug = slug
        self.name = name
    }

    /// The models meant to be shown, in OpenAI's order.
    public static func list(_ data: Data) -> [ChatGPTModel] {
        guard let o = JSON.parse(data) else { return [] }
        return JSON.dicts(o["models"]).compactMap { m -> ChatGPTModel? in
            guard JSON.string(m["visibility"]) == "list", let slug = JSON.string(m["slug"]), !slug.isEmpty else {
                return nil
            }
            let name = JSON.string(m["display_name"]) ?? ""
            return ChatGPTModel(slug: slug, name: name.isEmpty ? slug : name)
        }
    }
}

/// Everything the phone keeps about the ChatGPT sign-in, in the Keychain only. Printing it never shows a token or
/// the email.
public struct ChatGPTRecord: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
                             CustomReflectable {
    /// "urn:uuid:...", made once on this phone and kept for good.
    public var hostId = ""
    /// The client id OpenAI gave this phone at the first sign-in; kept after signing out.
    public var clientId: String?
    /// Who signed in (an id, not a name), to notice another account.
    public var subject: String?
    /// Only to show who is signed in.
    public var email: String?
    public var idToken: String?
    public var accessToken: String?
    public var refreshToken: String?
    /// When the access token runs out (epoch seconds).
    public var expiresAt: Double = 0
    public var scopes: [String] = []
    /// OpenAI no longer takes these tokens: the owner has to sign in again.
    public var signInAgain = false
    /// "You're using your ChatGPT plan" was read.
    public var welcomed = false
    public var models: [ChatGPTModel] = []
    public var modelsAt: Double = 0
    /// The chosen model; nil means the first in the list.
    public var model: String?

    public init() {}

    /// A record written by an older or newer app still opens: what is missing gets its usual value.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hostId = try c.decodeIfPresent(String.self, forKey: .hostId) ?? ""
        clientId = try c.decodeIfPresent(String.self, forKey: .clientId)
        subject = try c.decodeIfPresent(String.self, forKey: .subject)
        email = try c.decodeIfPresent(String.self, forKey: .email)
        idToken = try c.decodeIfPresent(String.self, forKey: .idToken)
        accessToken = try c.decodeIfPresent(String.self, forKey: .accessToken)
        refreshToken = try c.decodeIfPresent(String.self, forKey: .refreshToken)
        expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt) ?? 0
        scopes = try c.decodeIfPresent([String].self, forKey: .scopes) ?? []
        signInAgain = try c.decodeIfPresent(Bool.self, forKey: .signInAgain) ?? false
        welcomed = try c.decodeIfPresent(Bool.self, forKey: .welcomed) ?? false
        models = try c.decodeIfPresent([ChatGPTModel].self, forKey: .models) ?? []
        modelsAt = try c.decodeIfPresent(Double.self, forKey: .modelsAt) ?? 0
        model = try c.decodeIfPresent(String.self, forKey: .model)
    }

    public var description: String { return "ChatGPTRecord(" + (accessToken == nil ? "no tokens" : "tokens") + ")" }
    public var debugDescription: String { return description }
    public var customMirror: Mirror { return Mirror(self, children: [(label: String?, value: Any)]()) }

    public var signedIn: Bool { return accessToken != nil && !signInAgain }
    public var planAllowed: Bool { return scopes.contains(ChatGPT.planScope) }

    /// The chosen model when OpenAI still lists it, else the first one.
    public var modelInUse: ChatGPTModel? {
        return models.first { $0.slug == model } ?? models.first
    }

    public func encoded() -> Data? { return try? JSONEncoder().encode(self) }

    public static func decode(_ data: Data) -> ChatGPTRecord? {
        return try? JSONDecoder().decode(ChatGPTRecord.self, from: data)
    }
}

/// What the screens need to know about the sign-in: no tokens in here.
public struct ChatGPTStanding: Equatable, Sendable {
    public var signedIn = false
    public var signInAgain = false
    public var planAllowed = false
    public var email: String?
    public var welcomed = false
    /// This phone signed in before (its client id is kept).
    public var knownBefore = false
    public var models: [ChatGPTModel] = []
    public var model: ChatGPTModel?

    public init() {}

    public init(_ r: ChatGPTRecord) {
        signedIn = r.signedIn
        signInAgain = r.signInAgain
        planAllowed = r.planAllowed
        email = r.email
        welcomed = r.welcomed
        knownBefore = r.clientId != nil
        models = r.models
        model = r.modelInUse
    }

    /// True when ChatGPT can be asked while the laptop is off.
    public var canAnswer: Bool { return signedIn && planAllowed }
}

// MARK: - Refresh rules

public enum ChatGPTRefresh {
    /// A new access token is fetched when less than this is left.
    public static let before: TimeInterval = 300

    public static func due(expiresAt: Double, now: Date) -> Bool {
        return expiresAt - now.timeIntervalSince1970 < before
    }

    public enum Meaning: Equatable, Sendable {
        case tokens(ChatGPTTokens)
        /// The refresh token is no longer any good: sign in again.
        case terminal
        /// Trouble on the way or at OpenAI: keep the tokens, try later.
        case later
    }

    static let terminal: Set<String> = [
        "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
        "refresh_token_invalidated", "refresh_token_reused", "invalid_client",
    ]

    public static func meaning(status: Int, body: Data) -> Meaning {
        if (200..<300).contains(status) {
            if let t = ChatGPTTokens.parse(body) { return .tokens(t) }
            return .later
        }
        if (400..<500).contains(status), let c = code(body), terminal.contains(c) { return .terminal }
        return .later
    }

    /// The machine-readable code in {"error": "x"}, {"error": {"code": "x"}} or {"code": "x"}.
    static func code(_ body: Data) -> String? {
        guard let o = JSON.parse(body) else { return nil }
        if let s = JSON.string(o["error"]) { return s }
        if let e = JSON.dict(o["error"]) { return JSON.string(e["code"]) ?? JSON.string(e["type"]) }
        return JSON.string(o["code"])
    }
}

// MARK: - The network, as the session needs it

public struct ChatGPTAnswer: Sendable {
    public var status: Int
    public var data: Data

    public init(status: Int, data: Data) {
        self.status = status
        self.data = data
    }

    public var ok: Bool { return (200..<300).contains(status) }
}

/// A streaming answer that was opened: its lines, or the body of an error.
public struct ChatGPTOpened: Sendable {
    public var status: Int
    /// Only for a status outside 200-299.
    public var body: Data
    public var lines: AsyncThrowingStream<String, Error>

    public init(status: Int, body: Data, lines: AsyncThrowingStream<String, Error>) {
        self.status = status
        self.body = body
        self.lines = lines
    }
}

/// The app's network (URLSession); tests use a fake server.
public protocol ChatGPTNet: Sendable {
    func send(_ request: URLRequest) async throws -> ChatGPTAnswer
    func open(_ request: URLRequest) async throws -> ChatGPTOpened
}

// MARK: - The session

/// The one owner of the sign-in: every change goes through here and is kept at once. Refreshes run one at a time,
/// and not in the asking task, so stopping an answer never loses a fresh refresh token.
public actor ChatGPTSession {
    public private(set) var record: ChatGPTRecord
    private let net: ChatGPTNet
    private let keep: @Sendable (ChatGPTRecord) -> Void
    private let now: @Sendable () -> Date
    private let check: ChatGPTIdToken.SignatureCheck
    private var refreshing: Task<String, Error>?
    /// Goes up with each sign-in and sign-out, so a late refresh can't bring old tokens back.
    private var generation = 0
    private var pausedFor: ChatGPTFailure?
    private var pausedUntil = Date.distantPast

    static let modelsFor: TimeInterval = 24 * 3600

    public init(record: ChatGPTRecord, net: ChatGPTNet, check: @escaping ChatGPTIdToken.SignatureCheck,
                now: @escaping @Sendable () -> Date = { Date() },
                keep: @escaping @Sendable (ChatGPTRecord) -> Void) {
        self.record = record
        self.net = net
        self.check = check
        self.now = now
        self.keep = keep
    }

    /// The kept record could only be read after launch (the iPhone was still locked).
    public func adopt(_ r: ChatGPTRecord) {
        record = r
        generation += 1
    }

    // MARK: Signing in

    /// A fresh try. `another` starts as if for the first time, for a different ChatGPT account.
    public func begin(port: UInt16, another: Bool = false) -> ChatGPTAttempt {
        if record.hostId.isEmpty {
            record.hostId = "urn:uuid:" + UUID().uuidString.lowercased()
            keep(record)
        }
        let askAgain = record.idToken != nil && !record.planAllowed
        return ChatGPTAttempt(clientId: another ? nil : record.clientId, hostId: record.hostId, port: port,
                              idTokenHint: record.idToken, askAgain: askAgain)
    }

    /// The page came back with a code: swap it, check who it is, keep it. Returns true when the plan may be used.
    /// Until everything is checked, an earlier sign-in stays as it was.
    @discardableResult
    public func finish(_ attempt: ChatGPTAttempt, code: String, clientId issued: String) async throws -> Bool {
        if record.clientId == nil {
            record.clientId = issued
            keep(record)
        }
        let got = try await reach(attempt.exchangeRequest(code: code, clientId: issued))
        if got.status >= 500 { throw ChatGPTSignInError.unreachable }
        guard got.ok else {
            // OpenAI doesn't know this client id any more: the next try registers this phone again.
            if ChatGPTRefresh.code(got.data) == "invalid_client" && record.clientId == issued {
                record.clientId = nil
                keep(record)
            }
            throw ChatGPTSignInError.codeRefused
        }
        guard let tokens = ChatGPTTokens.parse(got.data), let idToken = tokens.id else {
            throw ChatGPTSignInError.notVerified
        }
        let keys = try await signingKeys()
        guard let who = ChatGPTIdToken.identity(idToken, keys: keys, clientId: issued, nonce: attempt.nonce,
                                                now: now(), signature: check) else {
            throw ChatGPTSignInError.notVerified
        }
        if !attempt.firstTime, let before = record.subject, before != who.subject {
            throw ChatGPTSignInError.otherAccount
        }
        if record.subject != who.subject {
            record.models = []
            record.modelsAt = 0
            record.model = nil
        }
        generation += 1
        pausedFor = nil
        record.clientId = issued
        record.subject = who.subject
        record.email = who.email
        record.idToken = idToken
        record.accessToken = tokens.access
        record.refreshToken = tokens.refresh
        record.expiresAt = now().timeIntervalSince1970 + tokens.expiresIn
        record.scopes = tokens.scopes ?? []
        record.signInAgain = false
        keep(record)
        return record.planAllowed
    }

    private func reach(_ request: URLRequest) async throws -> ChatGPTAnswer {
        do {
            return try await net.send(request)
        } catch {
            throw ChatGPTSignInError.unreachable
        }
    }

    private func endpoints() async throws -> ChatGPTEndpoints {
        let r = try await reach(ChatGPT.get(ChatGPT.configURL))
        guard r.ok, let e = ChatGPTEndpoints.parse(r.data) else { throw ChatGPTSignInError.unreachable }
        return e
    }

    private func signingKeys() async throws -> [ChatGPTKey] {
        let e = try await endpoints()
        let r = try await reach(ChatGPT.get(e.jwks))
        guard r.ok else { throw ChatGPTSignInError.unreachable }
        return ChatGPTKey.list(r.data)
    }

    /// "Got it" on the first card.
    public func welcomeRead() {
        record.welcomed = true
        keep(record)
    }

    // MARK: Signing out

    /// Tells OpenAI to end the session, then clears the tokens; the client id and the host id stay. False when OpenAI
    /// couldn't be told. `clearFirst` clears before telling (signing out of Atlas altogether).
    @discardableResult
    public func signOut(clearFirst: Bool = false) async -> Bool {
        // A refresh on its way would leave a newer token behind: wait for it.
        if let r = refreshing { _ = try? await r.value }
        let token = record.refreshToken
        let client = record.clientId
        if clearFirst { clear() }
        var told = token == nil
        if let t = token, let c = client {
            for _ in 0..<2 where !told { told = await revoke(t, client: c) }
        }
        if !clearFirst { clear() }
        return told
    }

    private func revoke(_ token: String, client: String) async -> Bool {
        guard let e = try? await endpoints(), let url = e.revocation else { return false }
        let request = ChatGPT.post(url, [("token", token), ("token_type_hint", "refresh_token"), ("client_id", client)])
        guard let r = try? await net.send(request) else { return false }
        return r.ok
    }

    private func clear() {
        generation += 1
        pausedFor = nil
        record.email = nil
        record.idToken = nil
        record.accessToken = nil
        record.refreshToken = nil
        record.expiresAt = 0
        record.scopes = []
        record.signInAgain = false
        record.models = []
        record.modelsAt = 0
        keep(record)
    }

    // MARK: The access token

    /// A token good for a request. `rejected` is the one OpenAI just answered 401 to: a newer one is returned, fetched
    /// when needed. Throws `.signInAgain`, `.notSignedIn` or `.unreachable`.
    public func accessToken(rejected: String? = nil) async throws -> String {
        if record.signInAgain { throw ChatGPTFailure.signInAgain }
        guard let token = record.accessToken else { throw ChatGPTFailure.notSignedIn }
        if let r = rejected {
            if token != r { return token }
            return try await refresh()
        }
        if !ChatGPTRefresh.due(expiresAt: record.expiresAt, now: now()) { return token }
        do {
            return try await refresh()
        } catch let f as ChatGPTFailure {
            // Couldn't refresh, but this one still has a moment left.
            if f == .unreachable && record.expiresAt - now().timeIntervalSince1970 > 15 { return token }
            throw f
        }
    }

    private func refresh() async throws -> String {
        if let r = refreshing { return try await r.value }
        let task = Task { try await self.refreshNow() }
        refreshing = task
        return try await task.value
    }

    private func refreshNow() async throws -> String {
        defer { refreshing = nil }
        guard let old = record.refreshToken, let client = record.clientId else {
            mustSignInAgain()
            throw ChatGPTFailure.signInAgain
        }
        let mine = generation
        let request = ChatGPT.post(ChatGPT.tokenURL, [
            ("grant_type", "refresh_token"),
            ("client_id", client),
            ("refresh_token", old),
            ("resource", ChatGPT.resource),
        ])
        guard let got = try? await net.send(request) else { throw ChatGPTFailure.unreachable }
        // Signed in again while this was on its way: that sign-in counts.
        guard mine == generation else { throw ChatGPTFailure.unreachable }
        switch ChatGPTRefresh.meaning(status: got.status, body: got.data) {
        case .tokens(let t):
            record.accessToken = t.access
            if let r = t.refresh { record.refreshToken = r }
            if let i = t.id { record.idToken = i }
            if let s = t.scopes { record.scopes = s }
            record.expiresAt = now().timeIntervalSince1970 + t.expiresIn
            keep(record)
            return t.access
        case .terminal:
            record.accessToken = nil
            record.refreshToken = nil
            record.expiresAt = 0
            mustSignInAgain()
            throw ChatGPTFailure.signInAgain
        case .later:
            throw ChatGPTFailure.unreachable
        }
    }

    /// OpenAI doesn't take this sign-in any more. The client id, the email and the ID token (as a hint) stay.
    func mustSignInAgain() {
        record.signInAgain = true
        keep(record)
    }

    // MARK: Models

    /// The model to ask, from the list kept for a day.
    func modelToAsk() async throws -> String {
        try await loadModels()
        guard let m = record.modelInUse else { throw ChatGPTFailure.unreachable }
        return m.slug
    }

    /// Fetches the models when the kept list is older than a day. An old list is better than none.
    public func loadModels() async throws {
        let age = now().timeIntervalSince1970 - record.modelsAt
        if !record.models.isEmpty && age >= 0 && age < ChatGPTSession.modelsFor { return }
        do {
            let list = try await fetchModels()
            record.models = list
            record.modelsAt = now().timeIntervalSince1970
            keep(record)
        } catch let f as ChatGPTFailure {
            if f == .unreachable && !record.models.isEmpty { return }
            throw f
        }
    }

    private func fetchModels() async throws -> [ChatGPTModel] {
        let first = try await accessToken()
        var got = try await askModels(first)
        if got.status == 401 {
            let second = try await accessToken(rejected: first)
            got = try await askModels(second)
        }
        if let f = ChatGPTAnswers.failure(status: got.status, body: got.data) {
            if f == .signInAgain { mustSignInAgain() }
            throw f
        }
        let list = ChatGPTModel.list(got.data)
        if list.isEmpty { throw ChatGPTFailure.unreachable }
        return list
    }

    private func askModels(_ token: String) async throws -> ChatGPTAnswer {
        guard let r = try? await net.send(ChatGPT.get(ChatGPT.modelsURL, token: token)) else {
            throw ChatGPTFailure.unreachable
        }
        return r
    }

    public func choose(model slug: String) {
        record.model = slug
        keep(record)
    }

    /// OpenAI didn't take the request: ask for the list of models again next time.
    func forgetModels() {
        record.modelsAt = 0
        keep(record)
    }

    // MARK: Pausing

    /// After "limit reached" or "not eligible" the plan is left alone for a moment, not asked again and again.
    func hold(_ why: ChatGPTFailure) {
        let seconds: TimeInterval
        switch why {
        case .limit: seconds = 120
        case .notEligible: seconds = 600
        case .signInAgain, .notSignedIn, .unreachable, .cutOff: return
        }
        pausedFor = why
        pausedUntil = now().addingTimeInterval(seconds)
    }

    func held() -> ChatGPTFailure? {
        return pausedUntil > now() ? pausedFor : nil
    }

    /// The owner went to look at the limit: ask again right away.
    public func resume() {
        pausedFor = nil
    }
}
