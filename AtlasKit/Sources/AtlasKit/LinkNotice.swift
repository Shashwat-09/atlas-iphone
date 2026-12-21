import Foundation

/// What the line at the top says about the laptop.
public enum LinkNotice: Equatable {
    /// Connected: no line.
    case none
    /// "Connecting to your laptop…"
    case connecting
    /// "Laptop is off."
    case off
}

/// Decides between "Connecting" and "Laptop is off". The laptop is only called off after a connection attempt really
/// failed, and never in the first seconds after the app was opened, came back to the front, or lost the link.
/// Once it is called off it stays that way through the next tries, so the line does not flicker.
public struct LinkWatch: Equatable {
    /// How long a new start stays "connecting" even when the first tries fail.
    public static let grace: TimeInterval = 8

    public private(set) var link: LinkState = .offline
    private var since: Date
    private var failed = false

    public init(now: Date = Date()) {
        since = now
    }

    /// The app was opened or came back to the front.
    public mutating func opened(now: Date) {
        since = now
        failed = false
    }

    /// The link changed. ".connecting" then ".offline" is a try that failed; ".online" then anything is a new start.
    public mutating func changed(to s: LinkState, now: Date) {
        if link == .online && s != .online {
            opened(now: now)
        } else if link == .connecting && s == .offline {
            failed = true
        }
        if s == .online { failed = false }
        link = s
    }

    public func notice(now: Date) -> LinkNotice {
        if link == .online { return .none }
        return failed && now.timeIntervalSince(since) >= LinkWatch.grace ? .off : .connecting
    }

    /// Seconds until `notice` may change by itself, or nil when only a link change can change it.
    public func recheck(now: Date) -> TimeInterval? {
        guard link != .online, failed else { return nil }
        let left = LinkWatch.grace - now.timeIntervalSince(since)
        return left > 0 ? left : nil
    }
}

/// When the laptop last answered this phone. Every answer counts; the disk is written at most every 30 seconds.
public struct LastSeen: Equatable {
    public static let writeEvery: TimeInterval = 30

    public private(set) var at: Date?
    private var written: Date?

    /// `saved` is the time read back from the disk.
    public init(saved: Date? = nil) {
        at = saved
        written = saved
    }

    /// The laptop said something. True when the time should be written to disk now.
    public mutating func heard(now: Date) -> Bool {
        at = now
        // A clock set back must not stop the writing.
        if let w = written, now >= w, now.timeIntervalSince(w) < LastSeen.writeEvery { return false }
        written = now
        return true
    }
}

public enum LinkWords {
    public static let connecting = "Connecting to your laptop\u{2026}"

    /// "Laptop is off. Last seen 3:42 PM." (today), or with the day when older.
    public static func off(lastSeen: Date?, now: Date = Date(), calendar: Calendar = .current,
                           locale: Locale = .current) -> String {
        guard let at = lastSeen else { return "Laptop is off. Nothing is saved on this phone yet." }
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate(calendar.isDate(at, inSameDayAs: now) ? "jmm" : "d MMM jmm")
        return "Laptop is off. Last seen \(f.string(from: at)). Showing what was saved."
    }

    /// The line at the top, or nil when there is nothing to say.
    public static func line(_ notice: LinkNotice, lastSeen: Date?, now: Date = Date(), calendar: Calendar = .current,
                            locale: Locale = .current) -> String? {
        switch notice {
        case .none: return nil
        case .connecting: return connecting
        case .off: return off(lastSeen: lastSeen, now: now, calendar: calendar, locale: locale)
        }
    }
}
