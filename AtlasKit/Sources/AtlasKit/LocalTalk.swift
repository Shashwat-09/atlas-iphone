import Foundation

/// The rules of recording a talk on the phone: 60-second parts, pauses, marks, and what still has to be sent.
/// Pure data and decisions; the microphone, the files' protection and the background upload are the app's.

public enum TalkRules {
    public static let sampleRate: Double = 16_000
    public static let bitRate = 32_000
    /// Every part is a whole playable file: a phone that dies loses only the part that was open.
    public static let partSeconds = 60
    public static let maxSeconds: Double = 4 * 3600
    /// Shorter than this is a slip of the finger, not a talk.
    public static let minSeconds: Double = 1
    public static let lowSpace: Int64 = 200_000_000
    /// Recording stops by itself here, with everything so far saved.
    public static let noSpace: Int64 = 40_000_000
    /// No sound from the microphone for this long while recording: it was taken without a word.
    public static let silentMic: Double = 5
}

// MARK: - Cutting the sound into parts

/// A piece of one buffer: `count` frames from `offset`, and whether the part is full after them.
public struct TalkSlice: Equatable, Sendable {
    public let offset: Int
    public let count: Int
    public let closes: Bool

    public init(offset: Int, count: Int, closes: Bool) {
        self.offset = offset
        self.count = count
        self.closes = closes
    }
}

/// Splits the stream of samples at exactly 60 s: the last sample of a part and the first of the next are neighbours,
/// so nothing is lost or heard twice where parts join.
public struct TalkCutter: Equatable, Sendable {
    public let framesPerPart: Int
    public private(set) var inPart = 0

    public init(framesPerPart: Int = Int(TalkRules.sampleRate) * TalkRules.partSeconds) {
        self.framesPerPart = max(1, framesPerPart)
    }

    public mutating func take(_ frames: Int) -> [TalkSlice] {
        var out: [TalkSlice] = []
        var offset = 0
        while offset < frames {
            let n = min(frames - offset, framesPerPart - inPart)
            inPart += n
            let full = inPart == framesPerPart
            out.append(TalkSlice(offset: offset, count: n, closes: full))
            offset += n
            if full { inPart = 0 }
        }
        return out
    }

    /// Ends the open part early (Pause, a call, Stop).
    public mutating func close() { inPart = 0 }
}

/// Loudness for the level line: 0 at about -50 dB, 1 at 0 dB, falling slowly so the line stays calm.
public struct TalkLevels: Equatable, Sendable {
    public private(set) var values: [Double]

    public init(count: Int = 40) { values = Array(repeating: 0, count: max(1, count)) }

    public static func loudness(rms: Double) -> Double {
        let db = 20 * log10(max(rms, 0.000_001))
        return min(max((db + 50) / 50, 0), 1)
    }

    public mutating func add(_ v: Double) {
        let last = values.last ?? 0
        values.removeFirst()
        values.append(v >= last ? v : max(v, last * 0.75))
    }

    public mutating func clear() { values = Array(repeating: 0, count: values.count) }
}

// MARK: - Recording, paused, cut off

/// Where a recording is. `cut`: a call or another app has the microphone; it goes on by itself afterwards.
public struct TalkFlow: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case idle, recording, paused, cut }

    public private(set) var phase: Phase = .idle
    private var quietSince: Double?

    public init() {}

    public var isOn: Bool { return phase != .idle }

    public mutating func start() {
        phase = .recording
        quietSince = nil
    }

    /// The person's own Pause. During a call it means: don't go on by yourself.
    public mutating func pause(now: Double) {
        guard phase == .recording || phase == .cut else { return }
        if phase == .recording { quietSince = now }
        phase = .paused
    }

    /// The microphone was taken at `now` (or the last sound came then). A paused talk stays paused.
    public mutating func cut(now: Double) {
        guard phase == .recording else { return }
        quietSince = now
        phase = .cut
    }

    /// Sound again. Gives how long nothing was recorded.
    public mutating func goOn(now: Double) -> Double {
        guard phase == .paused || phase == .cut else { return 0 }
        let gap = max(0, now - (quietSince ?? now))
        quietSince = nil
        phase = .recording
        return gap
    }

    public mutating func stop() {
        phase = .idle
        quietSince = nil
    }
}

// MARK: - A talk on the phone

extension LaptopAccount {
    /// The laptop's address in the one form laptops are compared by. It is kept with each talk and never logged.
    public var laptopKey: String { return originString.lowercased() }

    public static func laptopKey(of base: URL) -> String { return LaptopAccount(base: base, token: "").laptopKey }
}

public struct TalkPart: Codable, Equatable, Sendable {
    public let n: Int
    public var seconds: Double
    /// The laptop said it has it.
    public var sent: Bool

    public init(n: Int, seconds: Double, sent: Bool = false) {
        self.n = n
        self.seconds = seconds
        self.sent = sent
    }
}

/// `length` seconds that were not recorded, after `at` seconds of sound.
public struct TalkGap: Codable, Equatable, Sendable {
    public var at: Double
    public var length: Double

    public init(at: Double, length: Double) {
        self.at = at
        self.length = length
    }
}

/// One thing to send.
public enum TalkJob: Hashable, Sendable {
    case part(Int)
    case finish

    /// The name an upload carries, so a relaunched app knows what it was. Only ids: no title, no words.
    public func tag(_ talk: String) -> String {
        switch self {
        case .part(let n): return "part/\(n)/\(talk)"
        case .finish: return "finish/0/\(talk)"
        }
    }

    public static func parse(_ tag: String?) -> (talk: String, job: TalkJob)? {
        let p = (tag ?? "").split(separator: "/", omittingEmptySubsequences: false).map { String($0) }
        guard p.count == 3, let n = Int(p[1]), n >= 0, !p[2].isEmpty else { return nil }
        switch p[0] {
        case "part": return (p[2], .part(n))
        case "finish": return (p[2], .finish)
        default: return nil
        }
    }
}

/// What came back for one job.
public enum TalkAnswer: Equatable, Sendable {
    /// The laptop holds these parts.
    case stored([Int])
    /// The laptop has every part and made a talk of them.
    case finished(String)
    /// The laptop misses these parts.
    case missing([Int])
    /// No answer, or trouble: try again.
    case later
    /// It can't take it now, for a reason worth showing; it stays and is tried again.
    case notYet(String)
    /// The laptop said no, in its own words.
    case refused(String)

    /// Only an answer that really is the laptop's counts: a 200 without its {"ok": true, ...} is tried again.
    public static func from(_ job: TalkJob, status: Int, body: Data) -> TalkAnswer {
        let o = JSON.parse(body)
        switch status {
        case 200..<300:
            guard JSON.bool(o?["ok"]) == true else { return .later }
            switch job {
            case .part(let n):
                let have = ints(o?["have"])
                return have.contains(n) ? .stored(have) : .later
            case .finish:
                guard let m = JSON.idString(o?["meeting"]), !m.isEmpty else { return .later }
                return .finished(m)
            }
        case 409:
            let missing = ints(o?["missing"])
            return missing.isEmpty ? .later : .missing(missing)
        case 401, 403: return .notYet("Sign in to your laptop again to send it")
        case 404, 405: return .notYet("Update Atlas on your laptop. The talk is kept here until then.")
        case 408, 425, 429: return .later
        case 400..<500:
            let said = JSON.string(o?["error"]) ?? ""
            return .refused(said.isEmpty ? "Your laptop answered with error \(status)." : said)
        default: return .later
        }
    }

    static func ints(_ v: Any?) -> [Int] {
        return ((v as? [Any]) ?? []).compactMap { JSON.int($0) }
    }
}

/// GET /api/talk/{id}: what the laptop has of a talk.
public struct TalkStanding: Equatable, Sendable {
    public var have: [Int]
    public var meeting: String?

    public init?(status: Int, body: Data) {
        guard status >= 200 && status < 300, let o = JSON.parse(body), JSON.string(o["state"]) != nil else { return nil }
        have = TalkAnswer.ints(o["have"])
        meeting = JSON.idString(o["meeting"])
    }
}

/// A talk recorded on this phone, from the first second until the laptop's list shows it.
public struct LocalTalk: Codable, Equatable, Identifiable, Sendable {
    public enum Stage: String, Codable, Sendable {
        case recording
        /// Recorded; not everything is on the laptop yet.
        case waiting
        /// The laptop has every part and said so. The sound is gone from the phone.
        case sent
        case refused
    }

    public let id: String
    public var startedAt: Double
    /// The laptop it was recorded for (LaptopAccount.laptopKey). It is never sent to another one; nil: to none.
    public let laptop: String?
    public var parts: [TalkPart] = []
    /// Seconds of sound before each mark.
    public var marks: [Double] = []
    public var gaps: [TalkGap] = []
    public var stage: Stage = .recording
    public var error: String?
    /// Tries since the last one that got further, and when the last one was.
    public var tries = 0
    public var triedAt: Double?
    /// The laptop's id for it, once it has everything.
    public var meeting: String?
    public var sentAt: Double?
    /// The app was closed or the phone died while it recorded.
    public var cutShort = false

    public init(id: String = UUID().uuidString.lowercased(), startedAt: Double, laptop: String?) {
        self.id = id
        self.startedAt = startedAt
        self.laptop = laptop
    }

    /// Whether `key` is the laptop this talk belongs to.
    public func isFor(_ key: String?) -> Bool {
        guard let laptop, let key else { return false }
        return laptop == key
    }

    public var sound: Double { return parts.reduce(0) { $0 + $1.seconds } }

    /// Counts as "not sent": deleting it would lose it.
    public var isUnsent: Bool { return stage != .sent && !parts.isEmpty }

    // MARK: While it records

    public mutating func add(part n: Int, seconds: Double) {
        guard n == parts.count, seconds > 0 else { return }
        parts.append(TalkPart(n: n, seconds: seconds))
    }

    public mutating func mark(at sound: Double) {
        if let last = marks.last, sound - last < 1 { return }
        marks.append(max(0, sound))
    }

    public mutating func gap(at sound: Double, length: Double) {
        // Under half a second is the microphone changing over, not a pause.
        guard length >= 0.5 else { return }
        gaps.append(TalkGap(at: max(0, sound), length: length))
    }

    /// Recorded. False when there is nothing worth keeping.
    public mutating func stop() -> Bool {
        guard stage == .recording else { return true }
        guard sound >= TalkRules.minSeconds else { return false }
        stage = .waiting
        return true
    }

    // MARK: Sending

    /// What to send now to the laptop `key`: every part it doesn't have, in order; only then the finish. Nothing at
    /// all when the talk was recorded for another laptop.
    public func jobs(for key: String?, inFlight: Set<TalkJob> = []) -> [TalkJob] {
        guard stage == .waiting, isFor(key), !parts.isEmpty else { return [] }
        let left = parts.filter { !$0.sent }.map { TalkJob.part($0.n) }
        if left.isEmpty { return inFlight.contains(.finish) ? [] : [.finish] }
        return left.filter { !inFlight.contains($0) }
    }

    /// Seconds to wait before trying again: 0 at first, then longer, at most an hour.
    public var wait: Double {
        if tries <= 0 { return 0 }
        return [5, 20, 60, 300, 900, 3600][min(tries, 6) - 1]
    }

    public mutating func settle(_ job: TalkJob, _ answer: TalkAnswer, now: Double) {
        guard stage == .waiting else { return }
        switch answer {
        case .stored(let have):
            // Answers can overtake each other, so an older, shorter list takes nothing back.
            var further = false
            for i in parts.indices where !parts[i].sent && have.contains(parts[i].n) {
                parts[i].sent = true
                further = true
            }
            if further {
                tries = 0
                triedAt = nil
                error = nil
            }
        case .finished(let m):
            finish(m, now: now)
        case .missing(let list):
            tried(now)
            for i in parts.indices where list.contains(parts[i].n) { parts[i].sent = false }
        case .later:
            tried(now)
        case .notYet(let why):
            tried(now)
            error = why
        case .refused(let why):
            stage = .refused
            error = why
        }
    }

    /// Parts go out together and fail together: what fails within the waiting time is the same try.
    private mutating func tried(_ now: Double) {
        if let t = triedAt, now >= t, now < t + wait { return }
        tries += 1
        triedAt = now
    }

    /// The laptop's own full list, asked for after a cut or a restart. It also shows what the laptop no longer has.
    public mutating func settle(_ s: TalkStanding, now: Double) {
        guard stage == .waiting else { return }
        if let m = s.meeting, !m.isEmpty { return finish(m, now: now) }
        for i in parts.indices { parts[i].sent = s.have.contains(parts[i].n) }
    }

    private mutating func finish(_ m: String, now: Double) {
        for i in parts.indices { parts[i].sent = true }
        stage = .sent
        meeting = m
        sentAt = now
        tries = 0
        error = nil
    }

    /// The laptop is there again, or the person pressed Try again: no waiting.
    public mutating func again() {
        if stage == .refused { stage = .waiting }
        if stage == .waiting {
            tries = 0
            triedAt = nil
            error = nil
        }
    }

    // MARK: The finish

    /// Every time in the finish counts the pauses: seconds since the start of the talk, as on a watch. The parts hold
    /// only sound, so the laptop finds a moment in the joined sound by taking off the gaps before it.
    public func onTheWatch(_ sound: Double) -> Double {
        return sound + gaps.filter { $0.at < sound }.reduce(0) { $0 + $1.length }
    }

    public var finishBody: [String: Any] {
        func r(_ v: Double) -> Double { return (v * 10).rounded() / 10 }
        var before = 0.0
        var ranges: [[Double]] = []
        for g in gaps.sorted(by: { $0.at < $1.at }) where g.at < sound {
            ranges.append([r(g.at + before), r(g.at + before + g.length)])
            before += g.length
        }
        return ["title": "", "started_at": startedAt.rounded(), "parts": parts.count, "duration_s": r(onTheWatch(sound)),
                "marks": marks.map { r(onTheWatch($0)) }, "gaps": ranges]
    }
}

// MARK: - The two lists as one

public enum TalkList {
    /// The phone's own talks to show over the list of the laptop `key`: not the ones that list has by now. Laptops
    /// number their talks alike, so a number says something only about a talk of that same laptop.
    public static func onPhone(_ local: [LocalTalk], laptop: [Talk], key: String?) -> [LocalTalk] {
        let there = Set(laptop.map { $0.id })
        return local.filter { t in
            if t.parts.isEmpty { return false }
            guard let m = t.meeting else { return true }
            return t.isFor(key) && !there.contains(m)
        }.sorted { $0.startedAt > $1.startedAt }
    }

    /// Sent ones the phone can forget: the laptop's list has them, another laptop has them, or a week went by.
    public static func done(_ local: [LocalTalk], laptop: [Talk], key: String?, now: Double) -> [String] {
        let there = Set(laptop.map { $0.id })
        return local.filter { t in
            guard t.stage == .sent else { return false }
            return !t.isFor(key) || there.contains(t.meeting ?? "") || now - (t.sentAt ?? 0) > 7 * 86_400
        }.map { $0.id }
    }
}
