import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum SocketMessage {
    case text(String)
    case data(Data)
}

/// A WebSocket the PhoneLink drives. The real one wraps URLSessionWebSocketTask; tests use a fake.
public protocol SocketTransport: AnyObject {
    func connect(request: URLRequest)
    func send(text: String)
    /// Throws when the socket closed or failed.
    func receive() async throws -> SocketMessage
    func close(code: Int)
    /// Asks the other side for a sign of life. `alive` is called when it answers, and never when it does not.
    func ping(_ alive: @escaping @Sendable () -> Void)
}

public final class URLSessionSocketTransport: SocketTransport {
    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?
    private var session: URLSession?

    public init() {}

    public func connect(request: URLRequest) {
        let s = URLSession(configuration: URLSessionConfiguration.default)
        let t = s.webSocketTask(with: request)
        t.maximumMessageSize = 1_048_576
        lock.lock()
        session = s
        task = t
        lock.unlock()
        t.resume()
    }

    public func send(text: String) {
        let t = currentTask()
        t?.send(URLSessionWebSocketTask.Message.string(text)) { _ in }
    }

    public func ping(_ alive: @escaping @Sendable () -> Void) {
        currentTask()?.sendPing { error in
            if error == nil { alive() }
        }
    }

    private func currentTask() -> URLSessionWebSocketTask? {
        lock.lock()
        defer { lock.unlock() }
        return task
    }

    public func receive() async throws -> SocketMessage {
        guard let task = currentTask() else { throw AtlasError.notConnected }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<SocketMessage, Error>) in
            task.receive { result in
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let s): cont.resume(returning: SocketMessage.text(s))
                    case .data(let d): cont.resume(returning: SocketMessage.data(d))
                    @unknown default: cont.resume(throwing: AtlasError.badReply)
                    }
                case .failure(let error):
                    cont.resume(throwing: error)
                }
            }
        }
    }

    public func close(code: Int) {
        lock.lock()
        let t = task
        let s = session
        task = nil
        session = nil
        lock.unlock()
        let c = URLSessionWebSocketTask.CloseCode(rawValue: code) ?? URLSessionWebSocketTask.CloseCode.goingAway
        t?.cancel(with: c, reason: nil)
        s?.finishTasksAndInvalidate()
    }
}
