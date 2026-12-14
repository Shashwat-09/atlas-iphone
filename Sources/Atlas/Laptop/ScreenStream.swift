import Foundation
import UIKit
import Observation
import AtlasKit

/// One monitor of the laptop, as the stream's hello lists it.
struct ScreenMonitor: Identifiable, Equatable {
    var index: Int
    var label: String
    var width: Int
    var height: Int
    var primary: Bool
    var id: Int { return index }
}

enum ScreenPhase: Equatable {
    case connecting
    case live
    /// Ended on purpose or for good (signed out, stopped on the laptop, closed): do not retry.
    case stopped(String)
    /// Could not connect, even after the retries.
    case failed(String)
}

/// The 9-byte header in front of each binary frame.
struct ScreenFrameHeader: Equatable {
    var seq: UInt32
    var width: Int
    var height: Int
    var format: Int
}

/// The pure rules of the screen stream (CONTRACT section 7).
enum ScreenProto {
    static let headerSize = 9
    static let formatJPEG = 0
    static let maxRetries = 4
    static let pingSeconds: Double = 4
    static let maxInputPerSecond = 25
    static let maxText = 500

    /// Header of a binary frame, or nil when it is too short, has no picture bytes, or has a size of 0.
    static func parseHeader(_ frame: Data) -> ScreenFrameHeader? {
        if frame.count <= headerSize { return nil }
        let b = [UInt8](frame.prefix(headerSize))
        let seq = (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
        let w = (Int(b[4]) << 8) | Int(b[5])
        let h = (Int(b[6]) << 8) | Int(b[7])
        let fmt = Int(b[8])
        if w == 0 || h == 0 { return nil }
        return ScreenFrameHeader(seq: seq, width: w, height: h, format: fmt)
    }

    /// Seconds to wait before retry number n (1-based): 0.6 * n.
    static func retryWait(_ n: Int) -> Double { return 0.6 * Double(n) }

    static func shouldStop(afterClose code: Int) -> Bool {
        return code == 4401 || code == 4000 || code == 1000
    }

    static func closeReason(_ code: Int) -> String {
        switch code {
        case 4401: return "You're signed out. Sign in again."
        case 4000: return "Stopped on the laptop"
        case 1000: return "The screen closed"
        default: return "Lost the connection"
        }
    }
}

/// At most `perSecond` inputs in any 1000 ms (sliding window).
struct ScreenRateGate {
    private var stamps: [Double] = []
    let perSecond: Int

    init(perSecond: Int = ScreenProto.maxInputPerSecond) {
        self.perSecond = perSecond
    }

    private mutating func trim(_ nowMs: Double) {
        while let first = stamps.first, nowMs - first >= 1000 { stamps.removeFirst() }
    }

    /// True (and counts it) when one more input may go now.
    mutating func tryAcquire(_ nowMs: Double) -> Bool {
        trim(nowMs)
        if stamps.count >= perSecond { return false }
        stamps.append(nowMs)
        return true
    }

    /// Counts an input that must go anyway (a drag's end).
    mutating func force(_ nowMs: Double) {
        trim(nowMs)
        stamps.append(nowMs)
    }

    /// Milliseconds until a slot frees up (0 when one is free).
    mutating func waitMs(_ nowMs: Double) -> Double {
        trim(nowMs)
        if stamps.count < perSecond { return 0 }
        guard let first = stamps.first else { return 0 }
        return max(1, 1000 - (nowMs - first))
    }
}

/// The live laptop screen (CONTRACT section 7). Call open(), read phase / frame, call close() when the screen goes
/// away. Frames are JPEG; each is acknowledged after it is decoded so the laptop keeps two in flight.
/// Nothing here logs: no frame, text typed, or key is ever printed.
@MainActor @Observable
final class ScreenStream {
    private(set) var phase: ScreenPhase = .connecting
    private(set) var monitors: [ScreenMonitor] = []
    private(set) var monitor = 0
    private(set) var locked = false
    private(set) var allowInput = false
    /// The latest picture and its size as the laptop sent it.
    private(set) var frame: UIImage?
    private(set) var frameSize: CGSize = .zero
    /// The laptop's own words when it refuses an input. `errorStamp` changes every time, even for the same words.
    private(set) var lastError: String?
    private(set) var errorStamp = 0

    private let account: LaptopAccount
    @ObservationIgnored private var session: URLSession?
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var width = 1080
    @ObservationIgnored private var mode = "sharper"
    @ObservationIgnored private var closedByUs = true
    @ObservationIgnored private var receiveTask: Task<Void, Never>?
    @ObservationIgnored private var pingTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var gate = ScreenRateGate()
    @ObservationIgnored private var nextId = 1
    @ObservationIgnored private var pendingMove: CGPoint?

    init(account: LaptopAccount) {
        self.account = account
    }

    // MARK: Open and close

    func open(width: Int = 1080, mode: String = "sharper") {
        self.width = min(1600, max(720, width))
        self.mode = mode
        closedByUs = false
        attempt = 0
        retryTask?.cancel()
        retryTask = nil
        phase = .connecting
        connect()
    }

    /// Closes the socket and stops every timer. Safe to call twice.
    func close() {
        closedByUs = true
        generation += 1
        receiveTask?.cancel()
        pingTask?.cancel()
        retryTask?.cancel()
        flushTask?.cancel()
        receiveTask = nil
        pingTask = nil
        retryTask = nil
        flushTask = nil
        pendingMove = nil
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        session?.invalidateAndCancel()
        session = nil
    }

    private func connect() {
        if closedByUs { return }
        generation += 1
        let gen = generation
        receiveTask?.cancel()
        pingTask?.cancel()
        pingTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        session?.invalidateAndCancel()
        let s = URLSession(configuration: URLSessionConfiguration.ephemeral)
        let request = account.socketRequest("/api/screen/stream")
        let task = s.webSocketTask(with: request)
        task.maximumMessageSize = 8 * 1024 * 1024
        session = s
        socket = task
        task.resume()
        receiveTask = Task { @MainActor [weak self] in
            await self?.receiveLoop(task: task, gen: gen)
        }
    }

    // MARK: Receiving

    private func receiveLoop(task: URLSessionWebSocketTask, gen: Int) async {
        while !Task.isCancelled && gen == generation {
            do {
                let message = try await task.receive()
                if gen != generation { return }
                switch message {
                case .string(let text):
                    handleText(text, task: task)
                case .data(let data):
                    await handleFrame(data, task: task, gen: gen)
                @unknown default:
                    break
                }
            } catch {
                if gen != generation || closedByUs { return }
                ended(task: task)
                return
            }
        }
    }

    private func handleText(_ text: String, task: URLSessionWebSocketTask) {
        guard let j = JSON.parse(text), let type = JSON.string(j["type"]) else { return }
        switch type {
        case "hello":
            attempt = 0
            var list: [ScreenMonitor] = []
            let raws: [[String: Any]] = JSON.dicts(j["monitors"])
            for (i, m) in raws.enumerated() {
                let item = ScreenMonitor(index: JSON.int(m["index"]) ?? i,
                                         label: JSON.string(m["label"]) ?? "Screen \(i + 1)",
                                         width: JSON.int(m["width"]) ?? 0,
                                         height: JSON.int(m["height"]) ?? 0,
                                         primary: JSON.bool(m["primary"]) ?? false)
                list.append(item)
            }
            monitors = list
            monitor = JSON.int(j["monitor"]) ?? 0
            locked = JSON.bool(j["locked"]) ?? false
            allowInput = JSON.bool(j["allow_input"]) ?? false
            phase = .live
            sendJSON(["type": "config", "width": width, "format": "jpeg", "mode": mode], task: task)
            startPing(task: task)
        case "state":
            if let v = JSON.bool(j["locked"]) { locked = v }
            if let v = JSON.bool(j["allow_input"]) { allowInput = v }
            if let v = JSON.int(j["monitor"]) { monitor = v }
        case "input.result":
            if JSON.bool(j["ok"]) == false {
                let e = (JSON.string(j["error"]) ?? "").trimmingCharacters(in: .whitespaces)
                lastError = e.isEmpty ? "That didn't work." : e
                errorStamp += 1
            }
        default:
            break
        }
    }

    private func handleFrame(_ data: Data, task: URLSessionWebSocketTask, gen: Int) async {
        guard let h = ScreenProto.parseHeader(data), h.format == ScreenProto.formatJPEG else { return }
        let jpeg = Data(data.dropFirst(ScreenProto.headerSize))
        let image: UIImage? = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let img = UIImage(data: jpeg) else { return nil }
            return img.preparingForDisplay() ?? img
        }.value
        if gen != generation { return }
        if let image = image {
            frame = image
            frameSize = image.size
        }
        // Acknowledge after drawing so the laptop keeps about two frames in flight.
        sendJSON(["type": "ack", "seq": Int(h.seq)], task: task)
    }

    private func ended(task: URLSessionWebSocketTask) {
        pingTask?.cancel()
        pingTask = nil
        var code = task.closeCode.rawValue
        // A refused upgrade (signed out, too many viewers) comes as an HTTP code, not a close code.
        if let http = task.response as? HTTPURLResponse, http.statusCode == 401 || http.statusCode == 403 {
            code = 4401
        }
        if code == 0 { code = -1 }
        socket = nil
        if ScreenProto.shouldStop(afterClose: code) {
            phase = .stopped(ScreenProto.closeReason(code))
        } else {
            retry()
        }
    }

    private func retry() {
        if attempt >= ScreenProto.maxRetries {
            phase = .failed("Can't reach your laptop")
            return
        }
        attempt += 1
        let n = attempt
        phase = .connecting
        retryTask?.cancel()
        retryTask = Task { @MainActor [weak self] in
            let ns = UInt64(ScreenProto.retryWait(n) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
            if Task.isCancelled { return }
            self?.connect()
        }
    }

    private func startPing(task: URLSessionWebSocketTask) {
        pingTask?.cancel()
        pingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(ScreenProto.pingSeconds * 1_000_000_000))
                if Task.isCancelled { return }
                guard let s = self, !s.closedByUs else { return }
                s.sendJSON(["type": "ping"], task: task)
            }
        }
    }

    private func sendJSON(_ obj: [String: Any], task: URLSessionWebSocketTask) {
        guard let text = JSON.encodeString(obj) else { return }
        task.send(URLSessionWebSocketTask.Message.string(text)) { _ in }
    }

    // MARK: Input (x, y are 0...1 of the picture)

    func tap(_ p: CGPoint) { point("tap", p) }
    func doubleTap(_ p: CGPoint) { point("double_tap", p) }
    func longPress(_ p: CGPoint) { point("long_press", p) }
    func dragStart(_ p: CGPoint) { point("drag_start", p) }
    func dragMove(_ p: CGPoint) { point("drag_move", p) }
    func dragEnd(_ p: CGPoint) { point("drag_end", p) }

    func scroll(dx: Double, dy: Double) {
        send("scroll", ["dx": dx, "dy": dy])
    }

    func text(_ s: String) {
        if s.isEmpty { return }
        send("text", ["text": String(s.prefix(ScreenProto.maxText))])
    }

    func key(_ name: String) {
        send("key", ["key": name])
    }

    func selectMonitor(_ index: Int) {
        guard let task = socket else { return }
        sendJSON(["type": "monitor", "index": index], task: task)
    }

    private static func nowMs() -> Double {
        return Date().timeIntervalSince1970 * 1000
    }

    private func point(_ action: String, _ p: CGPoint) {
        let x = Double(min(1, max(0, p.x)))
        let y = Double(min(1, max(0, p.y)))
        switch action {
        case "drag_move":
            sendMove(x: x, y: y)
        case "drag_end":
            pendingMove = nil
            flushTask?.cancel()
            flushTask = nil
            send(action, ["x": x, "y": y], force: true)
        default:
            send(action, ["x": x, "y": y])
        }
    }

    private func sendMove(x: Double, y: Double) {
        if gate.tryAcquire(Self.nowMs()) {
            pendingMove = nil
            raw("drag_move", ["x": x, "y": y])
            return
        }
        pendingMove = CGPoint(x: x, y: y)
        if flushTask != nil { return }
        flushTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let s = self else { return }
                let wait = s.gate.waitMs(Self.nowMs())
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000)) }
                if Task.isCancelled { return }
                guard let s2 = self else { return }
                if let m = s2.pendingMove, s2.gate.tryAcquire(Self.nowMs()) {
                    s2.pendingMove = nil
                    s2.raw("drag_move", ["x": Double(m.x), "y": Double(m.y)])
                    break
                }
                if s2.pendingMove == nil { break }
            }
            self?.flushTask = nil
        }
    }

    private func send(_ action: String, _ body: [String: Any], force: Bool = false) {
        let now = Self.nowMs()
        let ok: Bool
        if force {
            gate.force(now)
            ok = true
        } else {
            ok = gate.tryAcquire(now)
        }
        if ok { raw(action, body) }
    }

    private func raw(_ action: String, _ body: [String: Any]) {
        guard let task = socket else { return }
        var obj = body
        obj["type"] = "input"
        obj["id"] = String(nextId)
        obj["action"] = action
        nextId += 1
        sendJSON(obj, task: task)
    }
}
