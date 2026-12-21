import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why ChatGPT gave no answer (or stopped before the end).
public enum ChatGPTFailure: Error, Equatable, Sendable {
    /// The plan's limit, or the limit the owner set for Atlas.
    case limit
    /// This account or workspace may not use its plan here.
    case notEligible
    case signInAgain
    case notSignedIn
    case unreachable
    /// The answer stopped before the end.
    case cutOff

    public var line: String {
        switch self {
        case .limit: return "Your ChatGPT limit is reached."
        case .notEligible: return "ChatGPT says your account can't use its plan in Atlas."
        case .signInAgain, .notSignedIn: return "Sign in to ChatGPT again in Settings."
        case .unreachable: return "Couldn't reach ChatGPT right now."
        case .cutOff: return "ChatGPT was cut off."
        }
    }
}

/// Asking ChatGPT with the owner's plan (OpenAI's Responses API).
public enum ChatGPTAnswers {
    public static let footerLine = "Laptop is off \u{2014} answered with ChatGPT"

    /// Only the fields the plan route takes; the words are the ones OfflineClaude uses.
    public static func body(model: String, instructions: String, history: [(user: String, atlas: String)],
                            question: String) -> [String: Any] {
        return [
            "model": model,
            "instructions": instructions,
            "input": OfflineClaude.messages(history: history, question: question),
            "store": false,
            "stream": true,
        ]
    }

    /// The POST to the Responses API. The token is only put in the header here; never print the request.
    public static func request(token: String, body: [String: Any]) -> URLRequest? {
        guard let data = JSON.encode(body) else { return nil }
        var r = URLRequest(url: ChatGPT.responsesURL)
        r.httpMethod = "POST"
        // A thinking model can stay quiet for a while before its first word.
        r.timeoutInterval = 120
        r.setValue("Bearer " + token, forHTTPHeaderField: "authorization")
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        r.setValue("text/event-stream", forHTTPHeaderField: "accept")
        r.httpBody = data
        return r
    }

    /// What an HTTP status means. 401 is `.signInAgain` here; the asker refreshes once before it believes it.
    public static func failure(status: Int, body: Data) -> ChatGPTFailure? {
        if (200..<300).contains(status) { return nil }
        let code = ChatGPTRefresh.code(body)
        switch status {
        case 401: return .signInAgain
        case 403: return .notEligible
        case 429: return code == nil || code == "subscription_sharing_usage_limit_exceeded" ? .limit : .unreachable
        default: return .unreachable
        }
    }

    /// The same for a code that comes inside the stream.
    static func failure(code: String?) -> ChatGPTFailure {
        switch code ?? "" {
        case "subscription_sharing_usage_limit_exceeded": return .limit
        case "subscription_sharing_user_not_eligible": return .notEligible
        default: return .unreachable
        }
    }

    /// Asks once and streams the answer; `onText` gets each new piece. Returns the whole text. Refreshes once on 401,
    /// tries once more on 503, and never repeats a request that said no. Throws ChatGPTFailure (`.cutOff`, or the
    /// reason, when words had already come) or CancellationError.
    @MainActor
    public static func ask(session: ChatGPTSession, net: ChatGPTNet, instructions: String,
                           history: [(user: String, atlas: String)], question: String, retryAfter: TimeInterval = 1.5,
                           onText: (String) -> Void) async throws -> String {
        if let f = await session.held() { throw f }
        let model = try await session.modelToAsk()
        let body = ChatGPTAnswers.body(model: model, instructions: instructions, history: history, question: question)
        var token = try await session.accessToken()
        var refreshed = false
        var retried = false
        while true {
            if Task.isCancelled { throw CancellationError() }
            guard let r = request(token: token, body: body) else { throw ChatGPTFailure.unreachable }
            let opened: ChatGPTOpened
            do {
                opened = try await net.open(r)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                throw ChatGPTFailure.unreachable
            }
            guard let f = failure(status: opened.status, body: opened.body) else {
                return try await read(opened.lines, session: session, onText: onText)
            }
            if opened.status == 401 && !refreshed {
                refreshed = true
                token = try await session.accessToken(rejected: token)
                continue
            }
            if opened.status == 503 && !retried {
                retried = true
                try await Task.sleep(nanoseconds: UInt64(max(0, retryAfter) * 1_000_000_000))
                continue
            }
            if f == .signInAgain { await session.mustSignInAgain() }
            if opened.status == 400 || opened.status == 404 { await session.forgetModels() }
            await session.hold(f)
            throw f
        }
    }

    @MainActor
    private static func read(_ lines: AsyncThrowingStream<String, Error>, session: ChatGPTSession,
                             onText: (String) -> Void) async throws -> String {
        var stream = ChatGPTStream()
        do {
            reading: for try await line in lines {
                switch stream.feed(line) {
                case .some(.text(let piece)):
                    onText(piece)
                case .some(.done):
                    break reading
                case .some(.failed(let f)):
                    await session.hold(f)
                    throw f
                case .none:
                    break
                }
            }
        } catch let f as ChatGPTFailure {
            throw f
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw stream.text.isEmpty ? ChatGPTFailure.unreachable : ChatGPTFailure.cutOff
        }
        if Task.isCancelled { throw CancellationError() }
        if stream.text.isEmpty { throw ChatGPTFailure.unreachable }
        if !stream.finished { throw ChatGPTFailure.cutOff }
        return stream.text
    }
}

/// Reads the Responses API stream one line at a time. Only `data:` lines matter; each one carries its own "type".
public struct ChatGPTStream {
    public enum Piece: Equatable, Sendable {
        case text(String)
        case done
        case failed(ChatGPTFailure)
    }

    public private(set) var text = ""
    public private(set) var finished = false

    public init() {}

    /// One line of the stream. Returns what it means for the reply, or nil for lines that change nothing visible.
    public mutating func feed(_ rawLine: String) -> Piece? {
        let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
        guard line.hasPrefix("data:") else { return nil }
        let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard let obj = JSON.parse(json), let type = JSON.string(obj["type"]) else { return nil }
        switch type {
        case "response.output_text.delta", "response.refusal.delta":
            guard let t = JSON.string(obj["delta"]), !t.isEmpty else { return nil }
            text += t
            return .text(t)
        case "response.completed":
            finished = true
            return .done
        case "response.failed":
            return stopped(ChatGPTAnswers.failure(code: JSON.string(JSON.dict(JSON.dict(obj["response"])?["error"])?["code"])))
        case "response.incomplete":
            return stopped(.unreachable)
        case "error":
            return stopped(ChatGPTAnswers.failure(code: JSON.string(obj["code"]) ?? JSON.string(JSON.dict(obj["error"])?["code"])))
        default:
            return nil
        }
    }

    /// With words already there, "couldn't reach" is not what happened: it was cut off.
    private func stopped(_ f: ChatGPTFailure) -> Piece {
        return .failed(f == .unreachable && !text.isEmpty ? .cutOff : f)
    }
}
