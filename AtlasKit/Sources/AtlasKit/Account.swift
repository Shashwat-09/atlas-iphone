import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum AtlasError: Error, LocalizedError, Equatable {
    case notConnected
    case laptop(String)
    case timeout
    case badReply
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .notConnected: return "Atlas isn't connected"
        case .laptop(let m): return m
        case .timeout: return "Atlas took too long to answer"
        case .badReply: return "Atlas sent an answer the phone can't read"
        case .http(let c): return "The laptop answered with error \(c)"
        }
    }
}

public enum SessionState: Equatable {
    case approved
    case pending(code: String)
    case none
    case unreachable
}

/// The laptop's address and this phone's session token, held in memory. The token is never printed.
public final class LaptopAccount: CustomStringConvertible, CustomDebugStringConvertible, Sendable {
    public let base: URL
    private let token: String

    public init(base: URL, token: String) {
        var s = base.absoluteString
        while s.hasSuffix("/") { s.removeLast() }
        self.base = URL(string: s) ?? base
        self.token = token
    }

    public var description: String { return "LaptopAccount(\(originString))" }
    public var debugDescription: String { return description }

    /// "https://host" or "https://host:port".
    public var originString: String {
        let scheme = base.scheme ?? "https"
        let host = base.host ?? ""
        if let p = base.port { return "\(scheme)://\(host):\(p)" }
        return "\(scheme)://\(host)"
    }

    public var host: String { return base.host ?? "" }

    /// For the app to put in the Keychain. Never log it.
    public func exportToken() -> String { return token }

    private func url(for path: String) -> URL {
        let p = path.hasPrefix("/") ? path : "/" + path
        return URL(string: originString + p) ?? base
    }

    public func request(_ path: String, method: String = "GET", origin: Bool = true) -> URLRequest {
        var req = URLRequest(url: url(for: path))
        req.httpMethod = method
        req.timeoutInterval = 20
        req.httpShouldHandleCookies = false
        req.setValue("__Host-buddy=\(token)", forHTTPHeaderField: "Cookie")
        if origin { req.setValue(originString, forHTTPHeaderField: "Origin") }
        req.setValue("AtlasiOS/1", forHTTPHeaderField: "User-Agent")
        return req
    }

    /// wss://host/path?query
    public func socketURL(_ pathAndQuery: String) -> URL {
        let p = pathAndQuery.hasPrefix("/") ? pathAndQuery : "/" + pathAndQuery
        var authority = base.host ?? ""
        if let port = base.port { authority += ":\(port)" }
        return URL(string: "wss://" + authority + p) ?? base
    }

    /// The upgrade request for a WebSocket: cookie, Origin, user agent. The timeout is longer than the laptop's 20 s
    /// ping interval, so a quiet socket is never timed out between two pings.
    public func socketRequest(_ pathAndQuery: String) -> URLRequest {
        var req = URLRequest(url: socketURL(pathAndQuery))
        req.timeoutInterval = 45
        req.httpShouldHandleCookies = false
        req.setValue("__Host-buddy=\(token)", forHTTPHeaderField: "Cookie")
        req.setValue(originString, forHTTPHeaderField: "Origin")
        req.setValue("AtlasiOS/1", forHTTPHeaderField: "User-Agent")
        return req
    }
}

enum HTTP {
    static func send(_ request: URLRequest, session: URLSession) async throws -> (Data, Int) {
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data, Int), Error>) in
            let task = session.dataTask(with: request) { data, response, error in
                if let error = error {
                    cont.resume(throwing: error)
                    return
                }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                cont.resume(returning: (data ?? Data(), code))
            }
            task.resume()
        }
    }

    static func postJSON(_ account: LaptopAccount, path: String, body: [String: Any], session: URLSession) async throws -> [String: Any] {
        var req = account.request(path, method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = JSON.encode(body) ?? Data("{}".utf8)
        let (data, code) = try await send(req, session: session)
        let obj = JSON.parse(data)
        if let err = obj?["error"] as? String { throw AtlasError.laptop(err) }
        if code < 200 || code >= 300 { throw AtlasError.http(code) }
        return obj ?? [:]
    }
}

public enum SessionAPI {
    /// GET /api/session. 401/403 or {"state":"none"} -> .none; no answer -> .unreachable.
    public static func check(_ account: LaptopAccount, session: URLSession = .shared) async -> SessionState {
        let req = account.request("/api/session", origin: false)
        do {
            let (data, code) = try await HTTP.send(req, session: session)
            if code == 401 || code == 403 { return .none }
            guard code >= 200 && code < 300, let obj = JSON.parse(data) else { return .unreachable }
            return parse(obj)
        } catch {
            return .unreachable
        }
    }

    public static func parse(_ obj: [String: Any]) -> SessionState {
        let state = (obj["state"] as? String) ?? ""
        switch state {
        case "approved": return .approved
        case "pending": return .pending(code: (obj["code"] as? String) ?? "")
        case "none": return .none
        default: return .unreachable
        }
    }

    /// POST /api/logout. True when the laptop took it.
    @discardableResult
    public static func signOut(_ account: LaptopAccount, session: URLSession = .shared) async -> Bool {
        do {
            _ = try await HTTP.postJSON(account, path: "/api/logout", body: [:], session: session)
            return true
        } catch {
            return false
        }
    }
}
