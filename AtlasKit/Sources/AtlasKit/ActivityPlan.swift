import Foundation

/// Which Claude session the Dynamic Island shows, and when it must go. Pure, so it is tested without a phone.
public enum ActivityPlan {
    /// A session with no news for this long is not running any more, whatever its status says.
    public static let workingLimit: TimeInterval = 10 * 60
    /// Waiting for an answer may take longer.
    public static let waitingLimit: TimeInterval = 30 * 60
    /// Without an update for this long, the activity says "Open Atlas to see".
    public static let staleAfter: TimeInterval = 2 * 60
    /// An unchanged activity is updated again this often while the app runs, so it does not go stale.
    public static let refreshEvery: TimeInterval = 60
    /// How long the app keeps updating it after it went to the background (iOS gives about 30 seconds).
    public static let backgroundSeconds: TimeInterval = 25
    /// How long the ended activity stays on the Lock Screen. It leaves the Dynamic Island at once.
    public static let lockScreenAfterEnd: TimeInterval = 10 * 60
    /// A reminder's countdown is over this long after it rang. The app looks every 30 s, so it ends within a minute.
    public static let afterRing: TimeInterval = 20

    public enum Work: Equatable {
        case show(AgentSession)
        case end
    }

    public static func isRunning(_ a: AgentSession, now: Double) -> Bool {
        let quiet = now - a.lastEventAt
        switch a.status {
        case "working": return quiet < workingLimit
        case "waiting": return quiet < waitingLimit
        default: return false
        }
    }

    /// The session to show. One that waits for an answer comes first, then the one already shown, then the newest.
    /// Nothing while the laptop is off. While the phone is only reconnecting, the shown one may stay, but no other
    /// one starts: what the phone knows then is old.
    public static func work(_ sessions: [AgentSession], showing: String?, notice: LinkNotice, now: Double) -> Work {
        if notice == .off { return .end }
        var running = sessions.filter { isRunning($0, now: now) }
        if notice == .connecting { running = running.filter { $0.id == showing } }
        let asking = running.filter { $0.status == "waiting" }
        let pool = asking.isEmpty ? running : asking
        if let id = showing, let same = pool.first(where: { $0.id == id }) { return .show(same) }
        guard let newest = pool.max(by: { $0.lastEventAt < $1.lastEventAt }) else { return .end }
        return .show(newest)
    }

    /// Whether to send the activity an update: something changed, or it would go stale.
    public static func needsUpdate(changed: Bool, lastUpdate: Date?, now: Date) -> Bool {
        guard !changed, let last = lastUpdate else { return true }
        return now.timeIntervalSince(last) >= refreshEvery || now < last
    }

    public static func reminderIsOver(ring: Date, now: Date) -> Bool {
        return now.timeIntervalSince(ring) >= afterRing
    }
}
