import Foundation

/// Talks: a recording made on the phone (or by the laptop), read and written up by the laptop, with who said what.
/// This file is what the laptop says about them; LocalTalk.swift is what the phone still holds.

public enum TalkState: String, Equatable, Sendable {
    case recording, reading, writing, ready, failed

    /// A state this app doesn't know yet counts as still being worked on.
    public static func from(_ v: Any?) -> TalkState {
        return TalkState(rawValue: JSON.string(v) ?? "") ?? .reading
    }

    public var isWorking: Bool { return self == .recording || self == .reading || self == .writing }
}

/// One line of the Talks list.
public struct Talk: Equatable, Identifiable, Sendable {
    public let id: String
    public var title: String
    public var at: Double
    public var seconds: Double
    public var fromPhone: Bool
    public var state: TalkState
    /// 0...1 while the laptop reads it.
    public var progress: Double
    public var hasNotes: Bool
    public var speakers: Int

    public init?(json: [String: Any]) {
        guard let id = JSON.idString(json["id"]), !id.isEmpty else { return nil }
        self.id = id
        title = JSON.string(json["title"]) ?? ""
        at = JSON.double(json["at"]) ?? 0
        seconds = max(0, JSON.double(json["duration_s"]) ?? 0)
        fromPhone = JSON.string(json["source"]) == "phone"
        state = TalkState.from(json["state"])
        progress = min(max(JSON.double(json["progress"]) ?? 0, 0), 1)
        hasNotes = JSON.bool(json["has_notes"]) ?? false
        speakers = max(0, JSON.count(json["speakers"]) ?? 0)
    }

    public static func list(_ json: [String: Any]) -> [Talk] {
        return JSON.dicts(json["items"]).compactMap { Talk(json: $0) }
    }

    /// The id as the laptop sent it: its meetings are numbered, so a number goes back as a number.
    public static func wire(_ id: String) -> Any {
        if let n = Int(id), String(n) == id { return n }
        return id
    }
}

public struct TalkAction: Equatable, Identifiable, Sendable {
    /// Its place in the laptop's list: what phone.talk.todo asks for.
    public let id: Int
    public var text: String
    public var who: String
    public var due: String
    public var isTodo: Bool

    /// "Sam, by Friday"
    public var detail: String? {
        var parts: [String] = []
        if !who.isEmpty { parts.append(who) }
        if !due.isEmpty { parts.append(due) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

public struct TalkMinutes: Equatable, Sendable {
    public var summary: String
    public var decisions: [String]
    public var actions: [TalkAction]
    public var questions: [String]

    public init?(json: Any?) {
        guard let d = JSON.dict(json) else { return nil }
        summary = (JSON.string(d["summary"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        decisions = JSON.strings(d["decisions"]).filter { !$0.isEmpty }
        questions = JSON.strings(d["questions"]).filter { !$0.isEmpty }
        // The index is the place in the laptop's own list, so an unreadable item must not move the ones after it.
        let raw = (d["actions"] as? [Any]) ?? []
        actions = raw.enumerated().compactMap { i, v in
            guard let a = JSON.dict(v), let text = JSON.string(a["text"]), !text.isEmpty else { return nil }
            return TalkAction(id: i, text: text, who: JSON.string(a["who"]) ?? "", due: JSON.string(a["due"]) ?? "",
                              isTodo: JSON.bool(a["todo"]) ?? false)
        }
    }

    public var isEmpty: Bool {
        return summary.isEmpty && decisions.isEmpty && actions.isEmpty && questions.isEmpty
    }
}

public struct TalkLine: Equatable, Sendable {
    public var from: Double
    public var to: Double
    public var speaker: String
    public var text: String

    public init(from: Double, to: Double, speaker: String, text: String) {
        self.from = from
        self.to = to
        self.speaker = speaker
        self.text = text
    }

    public init?(json: [String: Any]) {
        guard let text = JSON.string(json["text"])?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return nil }
        self.text = text
        from = max(0, JSON.double(json["t"]) ?? 0)
        to = max(from, JSON.double(json["end"]) ?? from)
        speaker = JSON.idString(json["speaker"]) ?? ""
    }
}

public struct TalkSpeaker: Equatable, Identifiable, Sendable {
    public let id: String
    public var name: String
    /// The owner gave it this name.
    public var named: Bool
    /// The laptop knew the voice.
    public var known: Bool
    public var seconds: Double

    public init?(json: [String: Any]) {
        guard let id = JSON.idString(json["id"]), !id.isEmpty else { return nil }
        self.id = id
        let n = (JSON.string(json["name"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        name = n.isEmpty ? id : n
        named = JSON.bool(json["named"]) ?? false
        known = JSON.bool(json["known"]) ?? false
        seconds = max(0, JSON.double(json["seconds"]) ?? 0)
    }

    public static func list(_ v: Any?) -> [TalkSpeaker] {
        return JSON.dicts(v).compactMap { TalkSpeaker(json: $0) }
    }

    /// A real name, not "Speaker 2": the naming sheet starts with it.
    public var givenName: String { return named || known ? name : "" }
}

/// What one voice said in one go, with the moments marked while it spoke.
public struct TalkTurn: Equatable, Identifiable, Sendable {
    public let id: Int
    public var speaker: String
    public var from: Double
    public var text: String
    public var marked: Bool

    /// Lines of the same voice in a row become one turn, cut when it is long or after a silence. A mark belongs to
    /// the turn that was being said, else to the one before it.
    public static func make(_ lines: [TalkLine], marks: [Double]) -> [TalkTurn] {
        var out: [TalkTurn] = []
        var end = 0.0
        for l in lines.sorted(by: { $0.from < $1.from }) {
            if let last = out.last, last.speaker == l.speaker, l.from - end < 20, last.text.count < 600 {
                out[out.count - 1].text += " " + l.text
            } else {
                out.append(TalkTurn(id: out.count, speaker: l.speaker, from: l.from, text: l.text, marked: false))
            }
            end = max(end, l.to)
        }
        guard !out.isEmpty else { return out }
        for m in marks {
            let i = out.lastIndex { $0.from <= m } ?? 0
            out[i].marked = true
        }
        return out
    }
}

/// Everything about one talk (phone.talk.get).
public struct TalkPage: Equatable, Sendable {
    public var talk: Talk
    public var minutes: TalkMinutes?
    public var speakers: [TalkSpeaker]
    public var turns: [TalkTurn]
    public var marks: [Double]

    public init?(json: [String: Any]) {
        guard let t = JSON.dict(json["talk"]), let talk = Talk(json: t) else { return nil }
        self.talk = talk
        minutes = TalkMinutes(json: json["minutes"])
        speakers = TalkSpeaker.list(json["speakers"])
        marks = ((json["marks"] as? [Any]) ?? []).compactMap { JSON.double($0) }.sorted()
        turns = TalkTurn.make(JSON.dicts(json["lines"]).compactMap { TalkLine(json: $0) }, marks: marks)
    }

    public func speaker(_ id: String) -> TalkSpeaker? { return speakers.first { $0.id == id } }

    /// The name to show over a turn. Never a guess: without one from the laptop it is the plain "Speaker".
    public func name(_ id: String) -> String { return speaker(id)?.name ?? "Speaker" }

    public mutating func setTodo(_ index: Int) {
        guard let i = minutes?.actions.firstIndex(where: { $0.id == index }) else { return }
        minutes?.actions[i].isTodo = true
    }
}

/// The words of the Talks pages.
public enum TalkWords {
    public static let tellPeople = "Tell people you're recording. In some places you must ask first."
    public static let waits = "Will be sent when your laptop is on"
    public static let otherLaptop = "Recorded for another laptop"

    /// "3:05", "1:02:09"
    public static func clock(_ seconds: Double) -> String {
        let s = Int(max(0, seconds.isFinite ? seconds : 0))
        let m = (s % 3600) / 60
        let two: (Int) -> String = { $0 < 10 ? "0\($0)" : "\($0)" }
        if s >= 3600 { return "\(s / 3600):\(two(m)):\(two(s % 60))" }
        return "\(m):\(two(s % 60))"
    }

    /// "45 s", "12 min", "1 h 5 min"
    public static func length(_ seconds: Double) -> String {
        let s = Int(max(0, seconds.isFinite ? seconds : 0).rounded())
        if s < 60 { return "\(s) s" }
        let m = Int((Double(s) / 60).rounded())
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    public static func people(_ n: Int) -> String { return n == 1 ? "1 person" : "\(n) people" }

    /// The line under a talk the laptop has.
    public static func detail(_ t: Talk) -> String {
        switch t.state {
        case .recording: return "Your laptop is recording it now"
        case .reading:
            let p = Int((t.progress * 100).rounded())
            return p > 0 ? "Your laptop is writing out the words, \(p)%" : "Your laptop is writing out the words"
        case .writing: return "Your laptop is making the notes"
        case .failed: return "The notes didn't work. Open it to try again."
        case .ready:
            var parts = [length(t.seconds)]
            if t.speakers > 0 { parts.append(people(t.speakers)) }
            if !t.hasNotes { parts.append("no notes yet") }
            return parts.joined(separator: ", ")
        }
    }

    /// The line under a talk that is still on the phone. `key`: the laptop this phone is signed in to.
    public static func detail(_ t: LocalTalk, online: Bool, key: String?) -> String {
        if t.stage != .recording && !t.isFor(key) { return otherLaptop }
        switch t.stage {
        case .recording: return "Recording"
        case .refused: return "Not sent. " + (t.error ?? "Your laptop said no.")
        case .sent: return "Sent. Your laptop is writing out the words."
        case .waiting:
            if let e = t.error { return e }
            if !online { return waits }
            let sent = t.parts.filter { $0.sent }.count
            if sent == 0 || t.parts.isEmpty { return "Sending to your laptop" }
            return "Sending to your laptop, \(Int(Double(sent) / Double(t.parts.count) * 100))%"
        }
    }

    /// The question before signing out, when talks would be lost. Nil when there is nothing to ask.
    public static func signOut(unsent: Int, recording: Bool) -> String? {
        if recording { return "You're recording a talk. Signing out stops it and deletes it." }
        if unsent == 0 { return nil }
        return unsent == 1 ? "1 talk on this iPhone was not sent yet. Signing out deletes it."
            : "\(unsent) talks on this iPhone were not sent yet. Signing out deletes them."
    }

    /// After the laptop signed this phone out: nothing is deleted without asking, and nothing goes to another laptop.
    public static func left(unsent: Int) -> String {
        return unsent == 1 ? "1 talk on this iPhone was not sent yet. It is sent only to the laptop it was recorded for, when you sign in to that one again."
            : "\(unsent) talks on this iPhone were not sent yet. Each is sent only to the laptop it was recorded for, when you sign in to that one again."
    }
}
