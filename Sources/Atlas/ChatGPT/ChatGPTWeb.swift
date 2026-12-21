import Foundation
import UIKit
import AtlasKit

/// The network for ChatGPT: a session of its own that keeps no cookies and no copies of answers on disk.
struct ChatGPTWeb: ChatGPTNet {
    private static let web: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// Short requests, above all a refresh, get to finish when the app goes to the background: OpenAI takes each
    /// refresh token once, so losing its answer would sign the owner out.
    func send(_ request: URLRequest) async throws -> ChatGPTAnswer {
        let hold = await BackgroundHold("Atlas ChatGPT")
        let result: Result<ChatGPTAnswer, Error>
        do {
            let (data, response) = try await ChatGPTWeb.web.data(for: request)
            result = .success(ChatGPTAnswer(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data))
        } catch {
            result = .failure(error)
        }
        await hold.end()
        return try result.get()
    }

    func open(_ request: URLRequest) async throws -> ChatGPTOpened {
        let (bytes, response) = try await ChatGPTWeb.web.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            var body = Data()
            for try await b in bytes {
                body.append(b)
                if body.count >= 65_536 { break }
            }
            return ChatGPTOpened(status: status, body: body, lines: AsyncThrowingStream<String, Error> { $0.finish() })
        }
        let lines = AsyncThrowingStream<String, Error> { c in
            let reading = Task {
                do {
                    for try await line in bytes.lines { c.yield(line) }
                    c.finish()
                } catch {
                    c.finish(throwing: error)
                }
            }
            c.onTermination = { _ in reading.cancel() }
        }
        return ChatGPTOpened(status: status, body: Data(), lines: lines)
    }
}

/// Asks iOS for a little time in the background until `end()`.
@MainActor
final class BackgroundHold {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // iOS calls this on the main thread when the time is up.
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
