import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The requests that carry a talk to the laptop (PUT part, POST finish, GET standing).
public enum TalkAPI {
    /// The request for one job. Its body is a file: a background upload takes nothing else.
    public static func request(_ account: LaptopAccount, talk: String, _ job: TalkJob) -> URLRequest {
        var req: URLRequest
        switch job {
        case .part(let n):
            req = account.request("/api/talk/\(talk)/part/\(n)", method: "PUT")
            req.setValue("audio/mp4", forHTTPHeaderField: "Content-Type")
        case .finish:
            req = account.request("/api/talk/\(talk)/finish", method: "POST")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        req.timeoutInterval = 120
        return req
    }

    /// What the laptop has of a talk, or nil when it didn't answer.
    public static func standing(_ account: LaptopAccount, talk: String, session: URLSession = .shared) async -> TalkStanding? {
        let req = account.request("/api/talk/\(talk)")
        guard let (data, code) = try? await HTTP.send(req, session: session) else { return nil }
        return TalkStanding(status: code, body: data)
    }
}

extension AtlasAPI {
    // MARK: Talks

    private static func ask(_ link: PhoneLink, _ type: String, _ id: String, _ more: [String: Any] = [:]) async throws -> [String: Any] {
        var p = more
        p["id"] = Talk.wire(id)
        let r = try await link.request(type, p, timeout: 30)
        if JSON.bool(r["ok"]) == false { throw AtlasError.laptop("That didn't work.") }
        return r
    }

    /// The laptop's own JSON for the list (kept on the phone for when the laptop is off).
    public static func talksRaw(_ link: PhoneLink, limit: Int = 50) async throws -> [String: Any] {
        return try await link.request("phone.talks.list", ["limit": limit], timeout: 30)
    }

    public static func talk(_ link: PhoneLink, id: String) async throws -> TalkPage {
        guard let page = TalkPage(json: try await ask(link, "phone.talk.get", id)) else { throw AtlasError.badReply }
        return page
    }

    public static func talkNotes(_ link: PhoneLink, id: String) async throws {
        _ = try await ask(link, "phone.talk.notes", id)
    }

    public static func talkRename(_ link: PhoneLink, id: String, title: String) async throws -> String {
        let r = try await ask(link, "phone.talk.rename", id, ["title": title])
        return JSON.string(r["title"]) ?? title
    }

    public static func talkTodo(_ link: PhoneLink, id: String, index: Int) async throws {
        _ = try await ask(link, "phone.talk.todo", id, ["index": index])
    }

    /// remember: the laptop keeps the voice, so later talks know it.
    public static func talkName(_ link: PhoneLink, id: String, speaker: String, name: String,
                                remember: Bool) async throws -> [TalkSpeaker] {
        let r = try await ask(link, "phone.talk.name", id, ["speaker": speaker, "name": name, "remember": remember])
        return TalkSpeaker.list(r["speakers"])
    }

    public static func talkDelete(_ link: PhoneLink, id: String) async throws {
        _ = try await ask(link, "phone.talk.delete", id)
    }
}
