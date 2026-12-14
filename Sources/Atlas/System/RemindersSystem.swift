import Foundation
import UIKit
import AtlasKit
import AtlasUI

/// Reminders that ring offline, notifications with Done/Snooze, AlarmKit, background refresh, the share queue.
///
/// Reminders use the pairing (PairingAPI), not the sign-in, so they keep working after sign-out. Files:
/// ReminderNotifications (notifications and the delegate), ReminderSync (fetch, plan, Done/Snooze),
/// AlarmKitReminders (iOS 26 alarms), LaptopNotices (laptop messages), BackgroundRefresh, ReminderStore.
@MainActor
enum RemindersSystem {
    private static var ringLikeAlarmWas = false
    private static var observer: NSObjectProtocol?

    static func launch() {
        ReminderNotifications.install()
        BackgroundRefresh.register()
        ringLikeAlarmWas = ReminderStore.ringLikeAlarm
        // Settings changes "Ring like an alarm" in the shared defaults: ask for permission and re-plan at once.
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                          queue: .main) { _ in
            MainActor.assumeIsolated { RemindersSystem.defaultsChanged() }
        }
    }

    static func becameActive(model: AtlasModel) {
        startWork(model: model)
    }

    static func wentToBackground(model: AtlasModel) {
        BackgroundRefresh.schedule()
    }

    static func signedIn(model: AtlasModel) {
        startWork(model: model)
    }

    /// Stops the laptop-message listener. Reminders stay: they use the pairing, not the session.
    static func signedOut() {
        LaptopNotices.stop()
    }

    // MARK: -

    private static func startWork(model: AtlasModel) {
        BackgroundRefresh.schedule()
        if model.signedIn { LaptopNotices.start(model: model) }
        let account = model.account
        Task { @MainActor in
            await ReminderNotifications.requestAuthorizationIfNeeded()
            if ReminderStore.ringLikeAlarm { _ = await AlarmKitReminders.requestAuthorization() }
            await ReminderSync.run()
            if let account = account { _ = await ShareQueue.flush(account: account) }
        }
    }

    private static func defaultsChanged() {
        let now = ReminderStore.ringLikeAlarm
        if now == ringLikeAlarmWas { return }
        ringLikeAlarmWas = now
        Task { @MainActor in
            if now { _ = await AlarmKitReminders.requestAuthorization() }
            await ReminderSync.replan()
        }
    }
}
