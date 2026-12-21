import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum LinkState: Equatable {
    case offline
    case connecting
    case online
    case signedOut
}

/// Read-only after it is made (the payload comes straight from JSONSerialization), so it can cross threads.
public struct AtlasEvent: @unchecked Sendable {
    public let type: String
    public let payload: [String: Any]
    public let ts: Double

    public init(type: String, payload: [String: Any] = [:], ts: Double = 0) {
        self.type = type
        self.payload = payload
        self.ts = ts
    }
}

private final class PendingRequest {
    let continuation: CheckedContinuation<[String: Any], Error>
    var timeout: DispatchWorkItem?

    init(_ continuation: CheckedContinuation<[String: Any], Error>) {
        self.continuation = continuation
    }
}

/// The /api/ws connection to the laptop. All state lives on one serial queue; callbacks go to `callbackQueue` (main).
/// Set onState / onEvent / callbackQueue before start().
public final class PhoneLink: @unchecked Sendable {
    public var onState: ((LinkState) -> Void)?
    public var onEvent: ((AtlasEvent) -> Void)?
    /// Where onState / onEvent are called. The main queue unless a test says otherwise.
    public var callbackQueue: DispatchQueue = DispatchQueue.main

    private let account: LaptopAccount
    private let transportFactory: () -> SocketTransport
    private let sessionCheck: (LaptopAccount) async -> SessionState
    private let q = DispatchQueue(label: "atlas.phonelink")

    private var running = false
    private var visible = false
    private var generation = 0
    private var connecting = false
    private var transport: SocketTransport?
    private var state: LinkState = .offline
    private var step = 0
    private var reconnectWork: DispatchWorkItem?
    private var visibleTimer: DispatchSourceTimer?
    private var pending: [String: PendingRequest] = [:]
    private var counter = 0
    /// Seconds per backoff unit (400 ms on the phone; tests make it tiny).
    private var unit: Double = 0.4
    /// How long a socket may take to say hello, and to answer "are you there" when the app comes back.
    private var helloWait: Double = 15
    private var pongWait: Double = 4
    /// Grows with every message, so an old "are you there" is not held against a socket that spoke since.
    private var heard = 0
    /// When the current try began (the session check, then the socket until its hello).
    private var tryBegan = DispatchTime.now()

    public init(account: LaptopAccount,
                transportFactory: @escaping () -> SocketTransport = { URLSessionSocketTransport() },
                sessionCheck: @escaping (LaptopAccount) async -> SessionState = { acc in await SessionAPI.check(acc) }) {
        self.account = account
        self.transportFactory = transportFactory
        self.sessionCheck = sessionCheck
    }

    /// Safety net for a link dropped without stop(): nothing else can touch the state now.
    deinit {
        reconnectWork?.cancel()
        visibleTimer?.cancel()
        transport?.close(code: 1000)
        for (_, p) in pending {
            p.timeout?.cancel()
            p.continuation.resume(throwing: AtlasError.notConnected)
        }
        pending = [:]
    }

    // MARK: public surface

    /// The next reconnect waits 400 * 2^backoffStep ms. Reset to 0 on hello.
    public var backoffStep: Int {
        return q.sync { step }
    }

    public var linkState: LinkState {
        return q.sync { state }
    }

    /// For tests: shrink the 400 ms backoff unit.
    public func setBackoffUnit(seconds: Double) {
        q.sync { unit = seconds }
    }

    /// For tests: shorter waits.
    public func setWaits(hello: Double, pong: Double) {
        q.sync {
            helloWait = hello
            pongWait = pong
        }
    }

    public func start() {
        q.async {
            self.running = true
            if self.transport == nil { self.beginConnect() }
        }
    }

    public func stop() {
        q.async {
            self.running = false
            self.generation += 1
            self.connecting = false
            self.reconnectWork?.cancel()
            self.reconnectWork = nil
            self.stopVisibleTimer()
            let t = self.transport
            self.transport = nil
            t?.close(code: 1000)
            self.failAll(AtlasError.notConnected)
            self.setState(.offline)
        }
    }

    public func setVisible(_ v: Bool) {
        q.async {
            self.visible = v
            if self.state == .online {
                self.sendVisible()
                self.updateVisibleTimer()
            }
        }
    }

    /// Reconnect now (app came to the foreground, network came back): no waiting out a long pause, no hanging on to
    /// a try or a socket that died while the app was asleep.
    public func kick() {
        q.async {
            guard self.running else { return }
            self.reconnectWork?.cancel()
            self.reconnectWork = nil
            self.step = 0
            if self.state == .online {
                self.checkAlive()
            } else if self.transport == nil && !self.connecting {
                self.beginConnect()
            } else if self.tryBegan + self.pongWait < DispatchTime.now() {
                self.restart()
            }
        }
    }

    public func request(_ type: String, _ payload: [String: Any] = [:], timeout: TimeInterval = 120) async throws -> [String: Any] {
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[String: Any], Error>) in
            self.q.async {
                self.sendRequest(type, payload, timeout, cont)
            }
        }
    }

    public func send(_ type: String, _ payload: [String: Any] = [:]) {
        q.async {
            guard self.state == .online, let t = self.transport else { return }
            if let text = self.frame(type: type, id: nil, payload: payload) { t.send(text: text) }
        }
    }

    // MARK: queue-only work

    private func frame(type: String, id: String?, payload: [String: Any]) -> String? {
        var obj: [String: Any] = ["type": type, "payload": payload]
        if let id = id { obj["id"] = id }
        return JSON.encodeString(obj)
    }

    private func sendRequest(_ type: String, _ payload: [String: Any], _ timeout: TimeInterval,
                             _ cont: CheckedContinuation<[String: Any], Error>) {
        guard state == .online, let t = transport else {
            cont.resume(throwing: AtlasError.notConnected)
            return
        }
        counter += 1
        let id = "k" + String(counter, radix: 36)
        guard let text = frame(type: type, id: id, payload: payload) else {
            cont.resume(throwing: AtlasError.badReply)
            return
        }
        let p = PendingRequest(cont)
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, let p = self.pending.removeValue(forKey: id) else { return }
            p.continuation.resume(throwing: AtlasError.timeout)
        }
        p.timeout = work
        pending[id] = p
        q.asyncAfter(deadline: .now() + timeout, execute: work)
        t.send(text: text)
    }

    private func failAll(_ error: Error) {
        let all = pending
        pending = [:]
        for (_, p) in all {
            p.timeout?.cancel()
            p.continuation.resume(throwing: error)
        }
    }

    private func setState(_ s: LinkState) {
        if state == s { return }
        state = s
        callbackQueue.async { [weak self] in
            self?.onState?(s)
        }
    }

    private func sendVisible() {
        guard state == .online, let t = transport else { return }
        if let text = frame(type: "phone.visible", id: nil, payload: ["visible": visible]) { t.send(text: text) }
    }

    private func stopVisibleTimer() {
        visibleTimer?.cancel()
        visibleTimer = nil
    }

    private func updateVisibleTimer() {
        stopVisibleTimer()
        guard visible && state == .online else { return }
        let timer = DispatchSource.makeTimerSource(queue: q)
        timer.schedule(deadline: .now() + 30, repeating: 30)
        timer.setEventHandler { [weak self] in
            self?.sendVisible()
        }
        timer.resume()
        visibleTimer = timer
    }

    /// Asks the open socket for a sign of life; without one it is dropped and a new one is opened at once.
    private func checkAlive() {
        guard let t = transport else { return }
        let before = heard
        t.ping { [weak self] in
            guard let self = self else { return }
            self.q.async { if self.transport === t { self.heard += 1 } }
        }
        q.asyncAfter(deadline: .now() + pongWait) { [weak self] in
            guard let self = self, self.running, self.transport === t, self.heard == before else { return }
            self.restart()
        }
    }

    /// Drops the current try or socket and starts a new one now.
    private func restart() {
        generation += 1
        connecting = false
        reconnectWork?.cancel()
        reconnectWork = nil
        stopVisibleTimer()
        let old = transport
        transport = nil
        old?.close(code: 1000)
        failAll(AtlasError.notConnected)
        beginConnect()
    }

    private func beginConnect() {
        guard running, !connecting, transport == nil else { return }
        connecting = true
        tryBegan = DispatchTime.now()
        setState(.connecting)
        let gen = generation
        let check = sessionCheck
        let acc = account
        Task { [weak self] in
            let s = await check(acc)
            guard let self = self else { return }
            self.q.async { self.afterCheck(s, gen) }
        }
    }

    private func afterCheck(_ s: SessionState, _ gen: Int) {
        guard running, gen == generation else { return }
        connecting = false
        switch s {
        case .none:
            running = false
            setState(.signedOut)
        case .approved:
            openSocket(gen)
        case .pending, .unreachable:
            setState(.offline)
            scheduleReconnect()
        }
    }

    private func openSocket(_ gen: Int) {
        let t = transportFactory()
        transport = t
        t.connect(request: account.socketRequest("/api/ws?visible=\(visible ? 1 : 0)&notices=1"))
        q.asyncAfter(deadline: .now() + helloWait) { [weak self] in
            guard let self = self, self.transport === t, self.state != .online else { return }
            self.closed(t)
        }
        Task { [weak self] in
            while true {
                do {
                    let m = try await t.receive()
                    guard let self = self else { return }
                    self.q.async { self.handle(m, t) }
                } catch {
                    guard let self = self else { return }
                    self.q.async { self.closed(t) }
                    return
                }
            }
        }
    }

    private func closed(_ t: SocketTransport) {
        guard transport === t else { return }
        transport = nil
        stopVisibleTimer()
        failAll(AtlasError.notConnected)
        t.close(code: 1000)
        guard running else { return }
        setState(.offline)
        // 4401 (signed out) and 4000 (replaced) both come back here: the session check before the next connect sorts them out.
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard running else { return }
        reconnectWork?.cancel()
        let waitSeconds = unit * pow(2.0, Double(step))
        step = min(step + 1, 6)
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.reconnectWork = nil
            if self.running && self.transport == nil { self.beginConnect() }
        }
        reconnectWork = work
        q.asyncAfter(deadline: .now() + waitSeconds, execute: work)
    }

    private func handle(_ m: SocketMessage, _ t: SocketTransport) {
        guard transport === t else { return }
        heard += 1
        var text: String?
        switch m {
        case .text(let s): text = s
        case .data(let d): text = String(data: d, encoding: .utf8)
        }
        guard let raw = text, let root = JSON.parse(raw), let type = root["type"] as? String else { return }
        let payload = (root["payload"] as? [String: Any]) ?? [:]
        if type == "reply" {
            guard let id = root["id"] as? String, let p = pending.removeValue(forKey: id) else { return }
            p.timeout?.cancel()
            if let err = payload["error"] as? String {
                p.continuation.resume(throwing: AtlasError.laptop(err))
            } else {
                p.continuation.resume(returning: payload)
            }
            return
        }
        let ev = AtlasEvent(type: type, payload: payload, ts: JSON.double(root["ts"]) ?? 0)
        if type == "hello" {
            step = 0
            setState(.online)
            sendVisible()
            updateVisibleTimer()
        }
        callbackQueue.async { [weak self] in
            self?.onEvent?(ev)
        }
    }
}
