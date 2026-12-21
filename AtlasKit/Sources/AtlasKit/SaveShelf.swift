import Foundation

/// What the phone keeps on disk of one save: its details (the laptop's JSON) and its cover picture.
public struct KeptSave: Codable, Equatable {
    /// What the list said when the details were fetched ("" = no details here).
    public var detail: String
    /// What the list said when the cover was fetched ("" = no cover here).
    public var cover: String
    public var detailBytes: Int
    /// Kept after a cover was dropped for room, so it is not fetched again and again.
    public var coverBytes: Int

    public init(detail: String = "", cover: String = "", detailBytes: Int = 0, coverBytes: Int = 0) {
        self.detail = detail
        self.cover = cover
        self.detailBytes = detailBytes
        self.coverBytes = coverBytes
    }
}

/// What to fetch and what to delete, newest save first.
public struct SaveShelfPlan: Equatable {
    public var details: [Int] = []
    public var covers: [Int] = []
    /// Items that are gone (or no longer among the newest): delete everything kept of them.
    public var drop: [Int] = []
    /// Covers to delete to stay under the size cap (their details stay).
    public var dropCovers: [Int] = []
}

/// The rules for keeping saves on the phone, so the Save tab looks the same while the laptop is off.
public enum SaveShelf {
    public static let maxItems = 120
    public static let maxBytes = 60_000_000
    /// What a cover is taken to weigh before it was fetched.
    static let guess = 90_000
    /// How many are fetched at the same time.
    public static let atOnce = 3

    /// Changes whenever the list shows something else about the item.
    public static func detailStamp(_ b: SaveBrief) -> String {
        let parts: [String] = [
            b.title, b.kind, b.source, b.line, b.collection, String(b.savedAt), b.status, String(b.partial),
            b.tags.joined(separator: ","), b.topic, b.state, b.remindAt.map { String($0) } ?? "",
            b.eventAt.map { String($0) } ?? "", b.planAt.map { String($0) } ?? "", b.place,
            b.thingNames.joined(separator: ","), b.note, String(b.cover),
        ]
        return hash(parts.joined(separator: "\u{1F}"))
    }

    /// Changes only when the picture may be another one (a save that was read again).
    public static func coverStamp(_ b: SaveBrief) -> String {
        return hash([b.title, b.kind, b.status, String(b.partial)].joined(separator: "\u{1F}"))
    }

    /// FNV-1a: the same text gives the same stamp on every launch (Swift's own hash does not).
    static func hash(_ s: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return String(h, radix: 16)
    }

    /// The newest saves, newest first.
    public static func newest(_ items: [SaveBrief], limit: Int = maxItems) -> [SaveBrief] {
        let sorted = items.sorted { a, b in a.savedAt == b.savedAt ? a.id > b.id : a.savedAt > b.savedAt }
        return Array(sorted.prefix(limit))
    }

    public static func plan(items: [SaveBrief], kept: [Int: KeptSave], limit: Int = maxItems,
                            maxBytes: Int = maxBytes) -> SaveShelfPlan {
        let wanted = newest(items, limit: limit)
        let ids = Set(wanted.map { $0.id })
        var p = SaveShelfPlan()
        p.drop = kept.keys.filter { !ids.contains($0) }.sorted()
        var used = kept.reduce(0) { $0 + (ids.contains($1.key) ? $1.value.detailBytes : 0) }
        for b in wanted {
            let k = kept[b.id]
            if k?.detail != detailStamp(b) { p.details.append(b.id) }
            let here = !(k?.cover ?? "").isEmpty
            guard b.cover else {
                if here { p.dropCovers.append(b.id) }
                continue
            }
            let known = k?.coverBytes ?? 0
            let size = known > 0 ? known : guess
            if used + size > maxBytes {
                if here { p.dropCovers.append(b.id) }
                continue
            }
            used += size
            if k?.cover != coverStamp(b) { p.covers.append(b.id) }
        }
        return p
    }

    /// The longest side, in pixels, a cover is made smaller to: about 600 px wide, never more than 1200 px tall, and
    /// never bigger than it was.
    public static func longSide(width: Double, height: Double) -> Int {
        guard width > 0, height > 0 else { return 600 }
        let wide = min(width, 600)
        return Int(min(max(wide, wide * height / width), 1200).rounded())
    }

    // MARK: The index file

    public static func encode(_ kept: [Int: KeptSave]) -> Data? {
        return try? JSONEncoder().encode(kept)
    }

    public static func decode(_ data: Data) -> [Int: KeptSave] {
        return (try? JSONDecoder().decode([Int: KeptSave].self, from: data)) ?? [:]
    }
}
