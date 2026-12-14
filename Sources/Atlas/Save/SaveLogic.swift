import Foundation
import CoreGraphics
import AtlasKit

/// The pure rules of the Save page: tabs, filters, the wall's two columns, and the words.
enum SaveTabs {
    static let all: [String] = ["All", "Reels", "Links", "Places", "Notes"]

    /// The laptop's kinds: reel, video, link, article, file, note.
    static func matches(_ tab: String, _ b: SaveBrief) -> Bool {
        switch tab {
        case "Reels": return b.kind == "reel" || b.kind == "video"
        case "Links": return b.kind == "link" || b.kind == "article" || b.kind == "file"
        case "Places": return !b.place.isEmpty
        case "Notes": return b.kind == "note"
        default: return true
        }
    }

    static func isTall(_ kind: String) -> Bool { return kind == "reel" || kind == "video" }

    /// Width over height of a cover: reels and videos 9:16, notes square, everything else 16:9.
    static func aspect(_ kind: String) -> CGFloat {
        switch kind {
        case "reel", "video": return 9.0 / 16.0
        case "note": return 1.0
        default: return 16.0 / 9.0
        }
    }

    /// "33 things. 3 new today."
    static func summary(total: Int, newToday: Int) -> String {
        let first = total == 1 ? "1 thing." : "\(total) things."
        return newToday > 0 ? "\(first) \(newToday) new today." : first
    }

    static func newToday(_ items: [SaveBrief], startOfDay: Double) -> Int {
        return items.filter { $0.savedAt >= startOfDay }.count
    }

    /// "just now", "5 min ago", "3 h ago", "2 days ago", "6 weeks ago".
    static func ago(now: Double, then: Double) -> String {
        let d = max(0, now - then)
        if d < 60 { return "just now" }
        if d < 3600 { return "\(Int(d / 60)) min ago" }
        if d < 86400 { return "\(Int(d / 3600)) h ago" }
        if d < 14 * 86400 {
            let n = Int(d / 86400)
            return n == 1 ? "1 day ago" : "\(n) days ago"
        }
        let w = Int(d / (7 * 86400))
        return w == 1 ? "1 week ago" : "\(w) weeks ago"
    }

    /// A small steady tilt in degrees for a sticky note.
    static func tilt(_ id: Int) -> Double {
        let table: [Double] = [-1.5, 1.0, -0.5, 1.5, 0.5]
        let i = ((id % 5) + 5) % 5
        return table[i]
    }

    /// How tall a card is, in units of the column width (the cover plus about half a width for the words).
    static func height(_ b: SaveBrief) -> CGFloat {
        return 1.0 / aspect(b.kind) + 0.5
    }

    /// Two columns for the wall: each card goes into the shorter column.
    static func split(_ items: [SaveBrief]) -> (left: [SaveBrief], right: [SaveBrief]) {
        var left: [SaveBrief] = []
        var right: [SaveBrief] = []
        var hl: CGFloat = 0
        var hr: CGFloat = 0
        for b in items {
            if hl <= hr {
                left.append(b)
                hl += height(b)
            } else {
                right.append(b)
                hr += height(b)
            }
        }
        return (left, right)
    }

    static func startOfToday(now: Date = Date()) -> Double {
        return Calendar.current.startOfDay(for: now).timeIntervalSince1970
    }

    static func icon(_ kind: String) -> String {
        switch kind {
        case "reel", "video": return "play.rectangle"
        case "note": return "note.text"
        case "file": return "doc"
        default: return "link"
        }
    }

    /// What the laptop said, or a calm line.
    static func error(_ e: Error) -> String {
        if let a = e as? AtlasError {
            switch a {
            case .laptop(let m): return m
            case .notConnected: return "Can't reach your laptop."
            case .timeout: return "Your laptop didn't answer."
            default: return "That didn't work."
            }
        }
        return "That didn't work."
    }
}
