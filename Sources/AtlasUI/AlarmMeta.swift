// AlarmMeta.swift
// What Atlas puts on each system alarm (iOS 26 AlarmKit). The app sets the alarms (AlarmKitReminders); the widget
// extension draws the snooze countdown Live Activity (AlarmActivity). Both need the same type, so it lives here.

#if canImport(AlarmKit)
import AlarmKit

@available(iOS 26.0, *)
public struct AtlasAlarmMeta: AlarmMetadata {
    public var reminderId: Int

    public init(reminderId: Int) {
        self.reminderId = reminderId
    }
}
#endif
