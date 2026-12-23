import Foundation
import UIKit
import UserNotifications
import AtlasKit
import AtlasUI

/// Local notifications: the reminders that ring with no internet, and the laptop messages shown while the app runs.
enum ReminderNotifications {
    static let reminderCategory = "reminder"
    static let laptopCategory = "laptop"
    static let doneAction = "atlas.reminder.done"
    static let snoozeAction = "atlas.reminder.snooze"
    static let idPrefix = "reminder."

    static func identifier(_ id: Int) -> String { return idPrefix + String(id) }

    // MARK: setup (once, at launch)

    static func install() {
        let center = UNUserNotificationCenter.current()
        center.delegate = AtlasNotificationDelegate.shared

        let done = UNNotificationAction(identifier: doneAction, title: "Done", options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "checkmark.circle"))
        let snooze = UNNotificationAction(identifier: snoozeAction, title: "Snooze 10 Minutes", options: [],
                                          icon: UNNotificationActionIcon(systemImageName: "zzz"))
        // With previews hidden on the Lock Screen, the text of the reminder is replaced by this word.
        let reminder = UNNotificationCategory(identifier: reminderCategory, actions: [done, snooze], intentIdentifiers: [],
                                              hiddenPreviewsBodyPlaceholder: "Reminder", options: [])
        let laptop = UNNotificationCategory(identifier: laptopCategory, actions: [], intentIdentifiers: [],
                                            hiddenPreviewsBodyPlaceholder: "Message from Atlas", options: [])
        center.setNotificationCategories([reminder, laptop])
    }

    /// Asks once. Safe to call every time the app opens: it only asks while the answer is still "not asked".
    static func requestAuthorizationIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
    }

    // MARK: reminders

    private static func content(for r: Reminder) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = "Reminder"
        c.body = r.text
        c.sound = .default
        c.categoryIdentifier = reminderCategory
        c.threadIdentifier = "reminders"
        c.interruptionLevel = .timeSensitive
        c.userInfo = ["rid": r.id, "due": r.dueMs, "text": r.text]
        return c
    }

    private static func request(for r: Reminder) -> UNNotificationRequest {
        let date = Date(timeIntervalSince1970: Double(r.dueMs) / 1000.0)
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return UNNotificationRequest(identifier: identifier(r.id), content: content(for: r), trigger: trigger)
    }

    /// Makes the pending reminder notifications match `wanted`. ReminderPlan.reconcile keeps the soonest 60 inside
    /// 30 days, so with a few laptop messages on top the app stays under iOS's limit of 64 pending notifications.
    static func apply(wanted: [Reminder], nowMs: Int) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        var scheduled: [Reminder] = []
        for p in pending where p.identifier.hasPrefix(idPrefix) {
            let info = p.content.userInfo
            if let rid = info["rid"] as? Int, let due = info["due"] as? Int {
                scheduled.append(Reminder(id: rid, text: "", dueMs: due))
            } else if let n = Int(p.identifier.dropFirst(idPrefix.count)) {
                // One we cannot read back: treat it as stale so it is replaced.
                scheduled.append(Reminder(id: n, text: "", dueMs: 0))
            }
        }
        let diff = ReminderPlan.reconcile(scheduled: scheduled, wanted: wanted, nowMs: nowMs, rang: [:])
        let cancelIds = diff.cancel.map { identifier($0) }
        if !cancelIds.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: cancelIds)
            center.removeDeliveredNotifications(withIdentifiers: cancelIds)
        }
        for r in diff.schedule {
            try? await center.add(request(for: r))
        }
    }

    /// Removes the pending and shown notification of one reminder (it was ticked or snoozed).
    static func remove(id: Int) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier(id)])
        center.removeDeliveredNotifications(withIdentifiers: [identifier(id)])
    }

    /// Removes every reminder notification (the phone is no longer paired).
    static func removeAllReminders() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let ids = pending.map { $0.identifier }.filter { $0.hasPrefix(idPrefix) }
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
    }

    // MARK: laptop messages

    /// A message from the laptop (CONTRACT section 8), shown when the app is not on screen. Same tag = same notification.
    /// `page`: the route a tap opens, when the tab doesn't say it.
    static func postLaptop(title: String, body: String, tab: String, tag: String, conv: String?, loud: Bool,
                           page: String? = nil) async {
        let c = UNMutableNotificationContent()
        c.title = title.isEmpty ? "Atlas" : title
        c.body = body
        c.sound = .default
        c.categoryIdentifier = laptopCategory
        c.threadIdentifier = tab.isEmpty ? "atlas" : tab
        c.interruptionLevel = loud ? .timeSensitive : .active
        let route: String
        switch tab {
        case "buddy": route = page ?? "chat"
        case "laptop": route = page ?? "laptop"
        default: route = page ?? "home"
        }
        c.userInfo = ["url": AppRouter.url(route: route, conv: route == "chat" ? conv : nil).absoluteString]
        let id = "laptop." + (tag.isEmpty ? UUID().uuidString : tag)
        // A nil trigger shows it at once.
        let req = UNNotificationRequest(identifier: id, content: c, trigger: nil)
        try? await UNUserNotificationCenter.current().add(req)
    }
}

/// Shows banners while the app is open, and handles Done, Snooze and taps.
final class AtlasNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AtlasNotificationDelegate()

    // nonisolated: iOS calls these off the main thread; the actions hop to the main actor themselves.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        return [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        let rid = info["rid"] as? Int
        let text = (info["text"] as? String) ?? "Reminder"
        let due = (info["due"] as? Int) ?? 0
        let url = (info["url"] as? String).flatMap { URL(string: $0) }

        if action == ReminderNotifications.doneAction, let id = rid {
            await ReminderActions.done(id: id)
        } else if action == ReminderNotifications.snoozeAction, let id = rid {
            await ReminderActions.snooze(id: id, text: text, dueMs: due)
        } else if action == UNNotificationDefaultActionIdentifier, let u = url {
            await ReminderActions.open(u)
        }
    }
}
