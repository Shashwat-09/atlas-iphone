import Foundation

/// One "Use in a project" request, kept on the phone until the laptop confirms it. Holds no address and no key.
public struct ProjectRequest: Codable, Equatable, Identifiable {
    /// Made once. Sent as client_id with every try, so the laptop does nothing twice when its answer was lost.
    public let id: String
    public var saveId: Int?
    public var title: String
    public var project: String
    public var hint: String
    public var text: String
    public var at: Double
    /// The laptop's words when it said no: shown, and not tried again.
    public var error: String?

    public init(id: String = UUID().uuidString.lowercased(), saveId: Int? = nil, title: String, project: String,
                hint: String = "", text: String, at: Double = Date().timeIntervalSince1970, error: String? = nil) {
        self.id = id
        self.saveId = saveId
        self.title = title
        self.project = project
        self.hint = hint
        self.text = text
        self.at = at
        self.error = error
    }

    /// The form the laptop gets (POST /api/ship/report). Older laptops ignore client_id and hint.
    public var fields: [(String, String)] {
        var f = [("project", project), ("text", text), ("kind", "use"), ("client_id", id)]
        if !hint.isEmpty { f.append(("hint", hint)) }
        return f
    }
}

/// How one try ended.
public enum ProjectSendResult: Equatable {
    /// The laptop has it. The words are the laptop's own when nothing runs yet and the owner has a step to do there
    /// ("Ready in the Claude app on your laptop..."), else "".
    case sent(String)
    /// No answer, or the laptop had trouble: try again later.
    case later
    /// The laptop said no, in its own words.
    case refused(String)

    /// Any 2xx: sent. 4xx: refused. Everything else (5xx, a strange answer): later.
    public static func from(status: Int, body: Data) -> ProjectSendResult {
        switch status {
        case 200..<300:
            let answer = JSON.parse(body)
            guard JSON.bool(answer?["handoff"]) == true else { return .sent("") }
            return .sent(JSON.string(JSON.dict(answer?["job"])?["stage_words"]) ?? "")
        case 400..<500:
            let said = JSON.string(JSON.parse(body)?["error"]) ?? ""
            return .refused(said.isEmpty ? "The laptop answered with error \(status)." : said)
        default: return .later
        }
    }
}

/// The words after a request was sent.
public enum ProjectWords {
    public static func sent(to project: String, laptopSaid words: String) -> String {
        return words.isEmpty ? "Sent to \(project). You'll see it in Agents." : words
    }
}

/// The requests waiting for the laptop, oldest first. The app writes `encoded()` to a file after every change.
public struct ProjectQueue: Equatable {
    public private(set) var items: [ProjectRequest] = []

    public init() {}

    /// The ones to send, oldest first.
    public var waiting: [ProjectRequest] { return items.filter { $0.error == nil } }

    public func item(_ id: String) -> ProjectRequest? { return items.first { $0.id == id } }

    public mutating func add(_ r: ProjectRequest) {
        if item(r.id) == nil { items.append(r) }
    }

    /// Cancel, or take a refused one off the list.
    public mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
    }

    /// Only a confirmed request leaves the queue; a refused one stays with the laptop's words.
    public mutating func settle(_ id: String, _ result: ProjectSendResult) {
        switch result {
        case .sent: remove(id)
        case .later: break
        case .refused(let why):
            if let i = items.firstIndex(where: { $0.id == id }) { items[i].error = why }
        }
    }

    public func encoded() -> Data? { return try? JSONEncoder().encode(items) }

    public static func decode(_ data: Data) -> ProjectQueue {
        var q = ProjectQueue()
        q.items = (try? JSONDecoder().decode([ProjectRequest].self, from: data)) ?? []
        return q
    }
}
