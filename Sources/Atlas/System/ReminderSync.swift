import Foundation
import UIKit
import AtlasKit
import AtlasUI

/// One sync: send the phone's Done/Snooze to the laptop, fetch the reminders, and set the phone's notifications (or
/// alarms) to match. Without a network it still sets everything from the last list the phone kept.
@MainActor
enum ReminderSync {
    private static var running = false
    private static var again = false

    /// Returns true when the laptop answered. Calling it while a sync is running makes that one go round again.
    @discardableResult
    static func run() async -> Bool {
        if running {
            again = true
            return false
        }
        running = true
        defer { running = false }
        var ok = false
        repeat {
            again = false
            ok = await once()
        } while again
        return ok
    }

    private static func once() async -> Bool {
        guard let pair = SharedStore.loadPairing() else {
            // Not paired: nothing to ring. (Reminders use the pairing, not the sign-in.)
            ReminderStore.clearAll()
            await ReminderNotifications.removeAllReminders()
            _ = await AlarmKitReminders.sync(next: [], enabled: false)
            return false
        }
        let api = PairingAPI(base: pair.base)

        // 1. What was done on the phone goes to the laptop first.
        sending: for c in ReminderPlan.toSend(ReminderStore.changes, nowMs: ReminderStore.nowMs()) {
            do {
                try await api.todo(key: pair.key, change: c, nowMs: ReminderStore.nowMs())
                ReminderStore.markSent(c)
            } catch let e as AtlasError {
                switch e {
                case .http(let code):
                    if code == 429 || code >= 500 { break sending } // try again at the next sync
                    ReminderStore.markSent(c) // the laptop cannot use it (the to-do is gone): stop retrying
                case .laptop:
                    ReminderStore.markSent(c)
                default:
                    break sending
                }
            } catch {
                break sending // no network
            }
        }

        // 2. The laptop's list.
        var answered = false
        do {
            let f = try await api.reminders(key: pair.key, wantRelay: false)
            ReminderStore.fresh = f.reminders
            ReminderStore.changes = ReminderPlan.keepChanges(ReminderStore.changes, f.reminders, nowMs: ReminderStore.nowMs())
            answered = true
        } catch {
            answered = false // offline: keep going with the last list
        }

        // 3. Set what rings.
        await replan()
        return answered
    }

    /// Sets notifications (or alarms) from the last list plus the phone's own changes. No network needed.
    static func replan() async {
        let now = ReminderStore.nowMs()
        let wanted = ReminderPlan.withChanges(ReminderStore.fresh, ReminderStore.changes, nowMs: now)
        // Keeps the soonest 60 inside 30 days, without the ones that already rang.
        let next = ReminderPlan.reconcile(scheduled: [], wanted: wanted, nowMs: now, rang: [:]).next
        ReminderStore.writeCache(next)
        let alarmIds = await AlarmKitReminders.sync(next: next, enabled: ReminderStore.ringLikeAlarm)
        let notifyThese = next.filter { !alarmIds.contains($0.id) }
        await ReminderNotifications.apply(wanted: notifyThese, nowMs: now)
    }
}

/// Done and Snooze 10 Minutes, from a notification button. The phone part happens at once; the laptop part is kept
/// and retried at the next sync if there is no network.
@MainActor
enum ReminderActions {
    static func done(id: Int) async {
        ReminderStore.addChange(ReminderChange(id: id, action: ReminderChange.done, atMs: ReminderStore.nowMs()))
        ReminderNotifications.remove(id: id)
        await AlarmKitReminders.cancel(id: id)
        await ReminderSync.replan()
        await ReminderSync.run()
    }

    static func snooze(id: Int, text: String, dueMs: Int) async {
        let now = ReminderStore.nowMs()
        let until = now + ReminderPlan.snoozeMs
        var list = ReminderStore.fresh
        if !list.contains(where: { $0.id == id }) {
            list.append(Reminder(id: id, text: text, dueMs: dueMs > 0 ? dueMs : now))
            ReminderStore.fresh = list
        }
        ReminderStore.addChange(ReminderChange(id: id, action: ReminderChange.snooze, untilMs: until, atMs: now))
        ReminderNotifications.remove(id: id)
        await AlarmKitReminders.cancel(id: id)
        await ReminderSync.replan()
        await ReminderSync.run()
    }

    static func open(_ url: URL) async {
        _ = await UIApplication.shared.open(url, options: [:])
    }
}
