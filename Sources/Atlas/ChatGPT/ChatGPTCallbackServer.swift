import Foundation
import Network
import AtlasKit

/// The small listener OpenAI's sign-in page comes back to. It is bound to 127.0.0.1 only, so nothing outside this
/// iPhone reaches it, serves one sign-in, and closes after the callback, on cancel, or after 10 minutes.
/// What it answers is decided in AtlasKit.ChatGPTCallback. Everything here runs on its own queue.
final class ChatGPTCallbackServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "atlas.chatgpt-callback", qos: .userInitiated)
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var starting: CheckedContinuation<UInt16, Error>?
    private var waiting: CheckedContinuation<ChatGPTCallback.Outcome?, Never>?
    private var attempt: ChatGPTAttempt?
    /// The port of this sign-in, once known. It stays the same if the listener has to be opened again.
    private var port: UInt16?
    private var tries = 0
    private var closed = false

    /// Opens the listener and returns its port when it is ready for the page.
    func start() async throws -> UInt16 {
        queue.asyncAfter(deadline: .now() + ChatGPT.signInLimit) { [weak self] in self?.end(nil) }
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<UInt16, Error>) in
            queue.async {
                if self.closed || self.starting != nil || self.port != nil {
                    c.resume(throwing: ChatGPTSignInError.unreachable)
                    return
                }
                self.starting = c
                self.open(on: nil)
            }
        }
    }

    /// Waits for this try's callback. nil when it was closed first (cancelled, or 10 minutes went by).
    func callback(for attempt: ChatGPTAttempt) async -> ChatGPTCallback.Outcome? {
        return await withCheckedContinuation { (c: CheckedContinuation<ChatGPTCallback.Outcome?, Never>) in
            queue.async {
                if self.closed || self.waiting != nil {
                    c.resume(returning: nil)
                    return
                }
                self.attempt = attempt
                self.waiting = c
            }
        }
    }

    func close() {
        queue.async { self.end(nil) }
    }

    /// Back from the background, where iOS may have taken the listener away: opened again on the same port.
    func reopen() {
        queue.async {
            guard !self.closed, self.port != nil else { return }
            self.tries = 0
            self.again()
        }
    }

    // MARK: On the queue

    private func open(on wanted: UInt16?) {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let p: NWEndpoint.Port = wanted.flatMap { NWEndpoint.Port(rawValue: $0) } ?? .any
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: p)
        guard let l = try? NWListener(using: parameters) else {
            again()
            return
        }
        listener = l
        l.stateUpdateHandler = { [weak self, weak l] state in
            guard let self = self, let l = l, self.listener === l else { return }
            switch state {
            case .ready: self.ready(l)
            case .failed, .waiting: self.again()
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in
            if let self = self { self.take(c) } else { c.cancel() }
        }
        l.start(queue: queue)
    }

    private func ready(_ l: NWListener) {
        guard let got = l.port?.rawValue, got != 0 else {
            again()
            return
        }
        port = got
        starting?.resume(returning: got)
        starting = nil
    }

    /// The listener didn't open, or was taken away: once more, on the same port when the page already knows it.
    private func again() {
        listener?.cancel()
        listener = nil
        if closed { return }
        tries += 1
        if tries > 6 {
            end(nil)
            return
        }
        let next = port ?? UInt16.random(in: 49_152...65_000)
        let wait: Double = tries == 1 ? 0 : 0.4
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self = self, !self.closed, self.listener == nil else { return }
            self.open(on: next)
        }
    }

    private func take(_ c: NWConnection) {
        if closed || connections.count >= 16 {
            c.cancel()
            return
        }
        let id = ObjectIdentifier(c)
        connections[id] = c
        c.stateUpdateHandler = { [weak self, weak c] state in
            switch state {
            case .failed:
                c?.cancel()
            case .cancelled:
                self?.connections[id] = nil
            default:
                break
            }
        }
        c.start(queue: queue)
        read(c, have: Data())
        // Safari may open a connection and say nothing on it.
        queue.asyncAfter(deadline: .now() + 30) { [weak c] in c?.cancel() }
    }

    private func read(_ c: NWConnection, have: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self = self else {
                c.cancel()
                return
            }
            var all = have
            if let d = data { all.append(d) }
            if ChatGPTCallback.complete(all) || all.count >= ChatGPTCallback.maxRequest {
                self.reply(c, to: all)
            } else if isComplete || error != nil {
                c.cancel()
            } else {
                self.read(c, have: all)
            }
        }
    }

    private func reply(_ c: NWConnection, to request: Data) {
        let r = ChatGPTCallback.answer(request, attempt: attempt)
        // One callback per try: anything after it is 404.
        if r.outcome != nil { attempt = nil }
        c.send(content: r.http, contentContext: .finalMessage, isComplete: true,
               completion: .contentProcessed { [weak self] _ in
            // cancel() lets what was sent go out first.
            c.cancel()
            if let o = r.outcome { self?.end(o) }
        })
    }

    private func end(_ outcome: ChatGPTCallback.Outcome?) {
        if closed { return }
        closed = true
        attempt = nil
        listener?.cancel()
        listener = nil
        for c in connections.values { c.cancel() }
        connections = [:]
        starting?.resume(throwing: ChatGPTSignInError.unreachable)
        starting = nil
        waiting?.resume(returning: outcome)
        waiting = nil
    }
}
