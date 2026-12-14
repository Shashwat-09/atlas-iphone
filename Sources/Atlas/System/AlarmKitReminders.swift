import Foundation
import SwiftUI
import AtlasKit
import AtlasUI
#if canImport(AlarmKit)
import AlarmKit
#endif

// "Ring like an alarm": on iOS 26 a reminder can be a real system alarm (rings through silent mode and Focus, full
// screen, with Stop and Snooze 10 Minutes) instead of a notification. Everything that touches AlarmKit is in this one
// file. On an older iOS, or an SDK without AlarmKit, every function here does nothing and reminders stay notifications.

enum AlarmKitReminders {
    /// True when this iPhone and this build can use AlarmKit.
    static var isAvailable: Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }

    /// Asks for permission (the system asks once). True when alarms are allowed.
    static func requestAuthorization() async -> Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) { return await AlarmKitImpl.authorize(ask: true) }
        #endif
        return false
    }

    /// Makes the system alarms match `next` when `enabled` and allowed. Returns the ids now handled as alarms, so the
    /// caller leaves those out of the notifications. When not enabled, every alarm Atlas set is cancelled.
    static func sync(next: [Reminder], enabled: Bool) async -> Set<Int> {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            return await AlarmKitImpl.sync(next: next, enabled: enabled)
        }
        #endif
        return []
    }

    /// Cancels the alarm of one reminder (it was ticked or snoozed).
    static func cancel(id: Int) async {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) { AlarmKitImpl.cancel(id: id) }
        #endif
    }
}

#if canImport(AlarmKit)

// AtlasAlarmMeta (the alarm's metadata) lives in AtlasUI/AlarmMeta.swift: the widget extension needs it too, to draw
// the snooze countdown (AtlasWidgets/AlarmActivity.swift).

@available(iOS 26.0, *)
enum AlarmKitImpl {
    /// A fixed UUID per reminder id, so the same reminder is the same alarm every time.
    static func uuid(for id: Int) -> UUID {
        var hex = String(UInt64(max(id, 0)), radix: 16)
        if hex.count > 12 { hex = String(hex.suffix(12)) }
        while hex.count < 12 { hex = "0" + hex }
        return UUID(uuidString: "A71A5000-0000-4000-8000-" + hex) ?? UUID()
    }

    static func authorize(ask: Bool) async -> Bool {
        let manager = AlarmManager.shared
        switch manager.authorizationState {
        case .authorized:
            return true
        case .notDetermined:
            if !ask { return false }
            do {
                let state = try await manager.requestAuthorization()
                return state == .authorized
            } catch {
                return false
            }
        default:
            return false
        }
    }

    static func cancel(id: Int) {
        try? AlarmManager.shared.cancel(id: uuid(for: id))
        var map = ReminderStore.alarms
        if map.removeValue(forKey: id) != nil { ReminderStore.alarms = map }
    }

    static func sync(next: [Reminder], enabled: Bool) async -> Set<Int> {
        var have = ReminderStore.alarms
        // Switched off, or not allowed (yet): cancel what we set and leave everything to notifications.
        let allowed = enabled ? await authorize(ask: false) : false
        let wanted: [Reminder] = allowed ? next : []

        for (id, due) in have {
            let still = wanted.first(where: { $0.id == id })?.dueMs == due
            if !still {
                try? AlarmManager.shared.cancel(id: uuid(for: id))
                have.removeValue(forKey: id)
            }
        }

        var handled = Set<Int>()
        for r in wanted {
            if have[r.id] == r.dueMs {
                handled.insert(r.id)
                continue
            }
            do {
                try await schedule(r)
                have[r.id] = r.dueMs
                handled.insert(r.id)
            } catch {
                // This one could not be set as an alarm: it stays a notification.
            }
        }
        ReminderStore.alarms = have
        return handled
    }

    private static func schedule(_ r: Reminder) async throws {
        let title: LocalizedStringResource = "\(r.text)"
        let stop = AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle")
        let snooze = AlarmButton(text: "Snooze 10 Minutes", textColor: .white, systemImageName: "zzz")
        // The secondary button snoozes with the alarm's own countdown. This is the iOS 26.0 initializer: the one
        // without stopButton is iOS 26.1+ only (missing from a 26.0 SDK); from 26.1 the system draws its own Stop and
        // this one only gives a deprecation warning.
        let alert = AlarmPresentation.Alert(title: title, stopButton: stop, secondaryButton: snooze,
                                            secondaryButtonBehavior: .countdown)
        // What the snooze countdown shows (the widget extension draws it: AtlasWidgets/AlarmActivity.swift).
        // No pause button: a snooze is not paused.
        let snoozing = AlarmPresentation.Countdown(title: title)
        let attributes = AlarmAttributes(presentation: AlarmPresentation(alert: alert, countdown: snoozing),
                                         metadata: AtlasAlarmMeta(reminderId: r.id),
                                         tintColor: Color.orange)
        let date = Date(timeIntervalSince1970: Double(r.dueMs) / 1000.0)
        let countdown = Alarm.CountdownDuration(preAlert: nil, postAlert: Double(ReminderPlan.snoozeMs) / 1000.0)
        let configuration = AlarmManager.AlarmConfiguration(countdownDuration: countdown,
                                                            schedule: Alarm.Schedule.fixed(date),
                                                            attributes: attributes,
                                                            stopIntent: nil,
                                                            secondaryIntent: nil,
                                                            sound: .default)
        _ = try await AlarmManager.shared.schedule(id: uuid(for: r.id), configuration: configuration)
    }
}

#endif
