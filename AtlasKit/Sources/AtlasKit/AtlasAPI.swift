import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct TodoAdded: Equatable {
    public var id: Int
    public var dueAt: Double?
}

/// Typed helpers over PhoneLink.request for the messages in CONTRACT sections 3-7, 10 and 11.
public enum AtlasAPI {
    private static func call(_ link: PhoneLink, _ type: String, _ payload: [String: Any] = [:],
                             timeout: TimeInterval = 30) async throws -> [String: Any] {
        return try await link.request(type, payload, timeout: timeout)
    }

    /// A reply like {"ok":false,"error":".."}: throws the laptop's words.
    private static func okOrThrow(_ r: [String: Any]) throws {
        if let e = r["error"] as? String { throw AtlasError.laptop(e) }
        if let ok = JSON.bool(r["ok"]), ok == false { throw AtlasError.laptop("That didn't work.") }
    }

    // MARK: Home

    public static func today(_ link: PhoneLink) async throws -> Today {
        let r = try await todayRaw(link)
        guard let t = Today(json: r) else { throw AtlasError.badReply }
        return t
    }

    /// The laptop's own JSON for Home's today (the phone keeps it to show while the laptop is off).
    public static func todayRaw(_ link: PhoneLink) async throws -> [String: Any] {
        return try await call(link, "phone.today")
    }

    public static func todoSet(_ link: PhoneLink, id: Int, done: Bool? = nil, text: String? = nil) async throws {
        var p: [String: Any] = ["id": id]
        if let d = done { p["done"] = d }
        if let t = text { p["text"] = t }
        try okOrThrow(try await call(link, "todo.set", p))
    }

    public static func todoAdd(_ link: PhoneLink, text: String, dueAt: Double? = nil, when: String? = nil) async throws -> TodoAdded {
        var p: [String: Any] = ["text": text]
        if let d = dueAt { p["due_at"] = d }
        if let w = when { p["when"] = w }
        let r = try await call(link, "todo.add", p)
        guard let id = JSON.int(r["id"]) else { throw AtlasError.badReply }
        return TodoAdded(id: id, dueAt: JSON.double(r["due_at"]))
    }

    /// Sets (dueAt or when) or clears (clear: true) a reminder. Returns the new due time, nil when cleared.
    @discardableResult
    public static func todoRemind(_ link: PhoneLink, id: Int, dueAt: Double? = nil, when: String? = nil,
                                  clear: Bool = false) async throws -> Double? {
        var p: [String: Any] = ["id": id]
        if clear { p["clear"] = true }
        if let d = dueAt { p["due_at"] = d }
        if let w = when { p["when"] = w }
        let r = try await call(link, "todo.remind", p)
        return JSON.double(r["due_at"])
    }

    @discardableResult
    public static func todoSnooze(_ link: PhoneLink, id: Int, minutes: Int = 10) async throws -> Double? {
        let r = try await call(link, "todo.snooze", ["id": id, "minutes": minutes])
        return JSON.double(r["due_at"])
    }

    public static func todoDelete(_ link: PhoneLink, id: Int) async throws {
        try okOrThrow(try await call(link, "todo.delete", ["id": id]))
    }

    public static func timerCancel(_ link: PhoneLink, id: Int) async throws {
        try okOrThrow(try await call(link, "timer.cancel", ["id": id]))
    }

    public static func confirmAnswer(_ link: PhoneLink, id: String, choice: String) async throws {
        try okOrThrow(try await call(link, "confirm.answer", ["id": id, "choice": choice]))
    }

    /// choice: allow | deny | always | answer. answers maps a question to the chosen option label.
    public static func permissionAnswer(_ link: PhoneLink, id: String, choice: String,
                                        answers: [String: String] = [:], note: String = "") async throws {
        let p: [String: Any] = ["id": id, "choice": choice, "answers": answers, "note": note]
        try okOrThrow(try await call(link, "agent.permission.answer", p))
    }

    // MARK: Save

    public static func saveToday(_ link: PhoneLink) async throws -> SaveToday {
        return SaveToday(json: try await call(link, "save.today"))
    }

    public static func saveList(_ link: PhoneLink, q: String? = nil, collection: String? = nil, kind: String? = nil,
                                topic: String? = nil, view: String? = nil, limit: Int? = nil) async throws -> SaveList {
        return SaveList(json: try await saveListRaw(link, q: q, collection: collection, kind: kind, topic: topic, view: view, limit: limit))
    }

    /// The laptop's own JSON for the Save list (kept on the phone for when the laptop is off).
    public static func saveListRaw(_ link: PhoneLink, q: String? = nil, collection: String? = nil, kind: String? = nil,
                                   topic: String? = nil, view: String? = nil, limit: Int? = nil) async throws -> [String: Any] {
        var p: [String: Any] = [:]
        if let v = q, !v.isEmpty { p["q"] = v }
        if let v = collection { p["collection"] = v }
        if let v = kind { p["kind"] = v }
        if let v = topic { p["topic"] = v }
        if let v = view { p["view"] = v }
        if let v = limit { p["limit"] = min(v, 500) }
        return try await call(link, "save.list", p)
    }

    public static func saveGet(_ link: PhoneLink, id: Int) async throws -> SaveFull {
        guard let full = SaveFull(json: try await saveGetRaw(link, id: id)) else { throw AtlasError.badReply }
        return full
    }

    /// The laptop's own JSON for one save (kept on the phone for when the laptop is off).
    public static func saveGetRaw(_ link: PhoneLink, id: Int) async throws -> [String: Any] {
        let r = try await call(link, "save.get", ["id": id])
        try okOrThrow(r)
        guard let item = JSON.dict(r["item"]) else { throw AtlasError.badReply }
        return item
    }

    @discardableResult
    public static func saveAdd(_ link: PhoneLink, url: String? = nil, text: String? = nil, note: String? = nil) async throws -> SaveAdded {
        var p: [String: Any] = [:]
        if let v = url { p["url"] = v }
        if let v = text { p["text"] = v }
        if let v = note { p["note"] = v }
        return SaveAdded(json: try await call(link, "save.add", p))
    }

    public static func saveState(_ link: PhoneLink, id: Int, done: Bool) async throws {
        try okOrThrow(try await call(link, "save.state", ["id": id, "state": done ? "done" : ""]))
    }

    /// at: epoch seconds, or nil to clear the plan.
    public static func savePlan(_ link: PhoneLink, id: Int, at: Double?) async throws {
        var p: [String: Any] = ["id": id]
        p["at"] = at.map { $0 as Any } ?? NSNull()
        try okOrThrow(try await call(link, "save.plan", p))
    }

    public static func saveRemind(_ link: PhoneLink, id: Int, when: String) async throws {
        try okOrThrow(try await call(link, "save.remind", ["id": id, "when": when]))
    }

    public static func saveMove(_ link: PhoneLink, id: Int, collection: String) async throws {
        try okOrThrow(try await call(link, "save.move", ["id": id, "collection": collection]))
    }

    public static func saveRetry(_ link: PhoneLink, id: Int) async throws {
        try okOrThrow(try await call(link, "save.retry", ["id": id]))
    }

    public static func saveThing(_ link: PhoneLink, id: Int, state: String? = nil, rating: Int? = nil,
                                 thoughts: String? = nil, note: String? = nil) async throws {
        var p: [String: Any] = ["id": id]
        if let v = state { p["state"] = v }
        if let v = rating { p["rating"] = v }
        if let v = thoughts { p["thoughts"] = v }
        if let v = note { p["note"] = v }
        try okOrThrow(try await call(link, "save.thing", p))
    }

    // MARK: Chat

    /// cid: a new unique string per message; send the same cid again after a reconnect.
    public static func chatSend(_ link: PhoneLink, text: String, conv: String? = nil, cid: String = UUID().uuidString) async throws -> ChatSent {
        var p: [String: Any] = ["text": text, "mode": "chat", "cid": cid]
        if let c = conv { p["conv"] = c }
        return ChatSent(json: try await call(link, "chat.send", p))
    }

    public static func chatConversations(_ link: PhoneLink, q: String? = nil, before: Double? = nil,
                                         limit: Int = 30) async throws -> ConversationPage {
        var p: [String: Any] = ["limit": limit]
        if let v = q, !v.isEmpty { p["q"] = v }
        if let v = before { p["before"] = v }
        let r = try await call(link, "chat.conversations", p)
        return ConversationPage(items: JSON.dicts(r["items"]).compactMap { Conversation(json: $0) },
                                more: JSON.bool(r["more"]) ?? false)
    }

    public static func chatMessages(_ link: PhoneLink, conv: String, before: Double? = nil, limit: Int = 50) async throws -> MessagePage {
        var p: [String: Any] = ["conv": conv, "limit": limit]
        if let v = before { p["before"] = v }
        let r = try await call(link, "chat.messages", p)
        return MessagePage(conv: JSON.idString(r["conv"]) ?? conv,
                           title: JSON.string(r["title"]) ?? "",
                           source: JSON.string(r["source"]) ?? "",
                           more: JSON.bool(r["more"]) ?? false,
                           items: JSON.dicts(r["items"]).compactMap { ChatMessage(json: $0) })
    }

    @discardableResult
    public static func stop(_ link: PhoneLink) async throws -> Bool {
        let r = try await call(link, "assistant.stop")
        return JSON.bool(r["ok"]) ?? false
    }

    // MARK: Brain

    public static func brain(_ link: PhoneLink) async throws -> [BrainGroup] {
        let r = try await brainRaw(link)
        return JSON.dicts(r["groups"]).compactMap { BrainGroup(json: $0) }
    }

    /// The laptop's own JSON for the Brain list (kept on the phone for when the laptop is off).
    public static func brainRaw(_ link: PhoneLink) async throws -> [String: Any] {
        return try await call(link, "phone.brain")
    }

    /// The laptop's own JSON for one Brain group's things.
    public static func brainItemsRaw(_ link: PhoneLink, group: String) async throws -> [String: Any] {
        return try await call(link, "phone.brain.items", ["group": group])
    }

    public static func brainItems(_ link: PhoneLink, group: String, q: String? = nil) async throws -> [BrainItem] {
        var p: [String: Any] = ["group": group]
        if let v = q, !v.isEmpty { p["q"] = v }
        let r = try await call(link, "phone.brain.items", p)
        return JSON.dicts(r["items"]).compactMap { BrainItem(json: $0) }
    }

    public static func brainSearch(_ link: PhoneLink, q: String) async throws -> [BrainItem] {
        let r = try await call(link, "phone.brain.search", ["q": q])
        return JSON.dicts(r["items"]).compactMap { BrainItem(json: $0) }
    }

    /// What Atlas saved from chats, newest first.
    public static func learned(_ link: PhoneLink) async throws -> [LearnedItem] {
        return LearnedItem.list(try await learnedRaw(link))
    }

    /// The laptop's own JSON for Learned (kept on the phone for when the laptop is off).
    public static func learnedRaw(_ link: PhoneLink) async throws -> [String: Any] {
        return try await call(link, "phone.brain.learned")
    }

    /// Deletes one learned item; Atlas won't learn it again. Throws the laptop's words on an error.
    public static func deleteLearned(_ link: PhoneLink, text: String) async throws {
        try okOrThrow(try await call(link, "phone.brain.learned.delete", ["text": text]))
    }

    /// The brain map as the laptop sent it (nodes, edges, kinds, now, empty).
    public static func brainMap(_ link: PhoneLink) async throws -> [String: Any] {
        return try await call(link, "phone.brain.map")
    }

    public static func people(_ link: PhoneLink, q: String? = nil) async throws -> [String: Any] {
        var p: [String: Any] = [:]
        if let v = q, !v.isEmpty { p["q"] = v }
        return try await call(link, "phone.people", p)
    }

    public static func person(_ link: PhoneLink, id: String) async throws -> [String: Any] {
        return try await call(link, "phone.person", ["id": id])
    }

    // MARK: Laptop

    public static func laptop(_ link: PhoneLink) async throws -> LaptopInfo {
        return LaptopInfo(json: try await call(link, "phone.laptop"))
    }

    /// Quick buttons: "lock the screen", "mute", "volume down", "volume up", "next song".
    public static func command(_ link: PhoneLink, text: String) async throws {
        try okOrThrow(try await call(link, "command.text", ["text": text]))
    }

    /// action: play_pause, next, previous, stop, play, pause.
    public static func media(_ link: PhoneLink, action: String) async throws {
        try okOrThrow(try await call(link, "media.control", ["action": action]))
    }

    /// The reply as sent: {ok, away}. A reply with "error" ({ok:false, need_pin:true, error}) throws
    /// AtlasError.laptop(error) instead (PhoneLink does that for every reply), so the caller sees the laptop's words.
    public static func awayStatus(_ link: PhoneLink) async throws -> [String: Any] {
        return try await call(link, "away.status")
    }

    public static func awayOn(_ link: PhoneLink) async throws -> [String: Any] {
        return try await call(link, "away.on")
    }

    public static func awayOff(_ link: PhoneLink) async throws -> [String: Any] {
        return try await call(link, "away.off")
    }

    // MARK: Unlock with Face ID (CONTRACT section 10)

    public static func unlockStatus(_ link: PhoneLink) async throws -> UnlockStatus {
        return UnlockStatus(json: try await call(link, "unlock.status"))
    }

    /// Reply {ok:true, options:{challenge, rpId, allowCredentials, userVerification, timeout}, expires_in}.
    /// {ok:false, error, why, wait?} throws AtlasError.laptop(error) (so do unlockFinish and devicekeyFinish).
    public static func unlockBegin(_ link: PhoneLink, away: Bool) async throws -> [String: Any] {
        return try await call(link, "unlock.begin", ["away": away])
    }

    /// credential: DeviceKeyMath.assertion(...). Reply {ok:true, unlocked, away} or {ok:false, error, why}.
    public static func unlockFinish(_ link: PhoneLink, credential: [String: Any]) async throws -> [String: Any] {
        return try await call(link, "unlock.finish", ["credential": credential])
    }

    public static func devicekeyBegin(_ link: PhoneLink) async throws -> DeviceKeyChallenge {
        let r = try await call(link, "devicekey.begin")
        try okOrThrow(r)
        guard let c = DeviceKeyChallenge(json: r) else { throw AtlasError.badReply }
        return c
    }

    /// All values base64url without padding (credential id, x and y 32 bytes, DER signature). challenge: the one
    /// devicekey.begin gave (optional; the laptop takes this phone's newest). Waits up to 100 s, because the laptop
    /// waits for the owner to press OK.
    public static func devicekeyFinish(_ link: PhoneLink, credentialId: String, x: String, y: String,
                                       signature: String, name: String, platform: String = "ios",
                                       challenge: String? = nil) async throws -> [String: Any] {
        var p: [String: Any] = ["credential_id": credentialId, "x": x, "y": y, "signature": signature,
                                "name": name, "platform": platform]
        if let challenge { p["challenge"] = challenge }
        return try await call(link, "devicekey.finish", p, timeout: 100)
    }

    // MARK: Theme

    public static func lookSet(_ link: PhoneLink, theme: String? = nil, mode: String? = nil) async throws {
        var p: [String: Any] = [:]
        if let t = theme { p["theme"] = t }
        if let m = mode { p["mode"] = m }
        try okOrThrow(try await call(link, "look.set", p))
    }

    // MARK: Plain HTTP (share extension, voice)

    /// POST /api/save/add with a JSON body: for the share extension, which has no socket.
    public static func saveAddHTTP(account: LaptopAccount, url: String? = nil, text: String? = nil, note: String? = nil,
                                   session: URLSession = .shared) async throws {
        var body: [String: Any] = [:]
        if let v = url { body["url"] = v }
        if let v = text { body["text"] = v }
        if let v = note { body["note"] = v }
        let r = try await HTTP.postJSON(account, path: "/api/save/add", body: body, session: session)
        if let ok = JSON.bool(r["ok"]), ok == false { throw AtlasError.laptop("That didn't save.") }
    }

    /// POST /api/voice?only=text with the raw recording (AAC "audio/mp4"). Returns the words.
    public static func transcribe(account: LaptopAccount, audio: Data, mime: String,
                                  session: URLSession = .shared) async throws -> String {
        var req = account.request("/api/voice?only=text", method: "POST")
        req.setValue(mime, forHTTPHeaderField: "Content-Type")
        req.httpBody = audio
        req.timeoutInterval = 90
        let (data, code) = try await HTTP.send(req, session: session)
        let obj = JSON.parse(data)
        if let e = obj?["error"] as? String { throw AtlasError.laptop(e) }
        if code < 200 || code >= 300 { throw AtlasError.http(code) }
        return (obj?["text"] as? String) ?? ""
    }
}
