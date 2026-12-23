// Bundle.swift
// The widget extension: widgets, the Control Center control and the Live Activities (a reminder counting down,
// Claude working, a talk being recorded, and on iOS 26 the system alarm's snooze countdown).

import SwiftUI
import WidgetKit
import AppIntents
import AtlasUI

@main
struct AtlasWidgetBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        NextReminderWidget()
        LockWidget()
        TalkControl()
        ReminderLiveActivity()
        WorkLiveActivity()
        TalkLiveActivity()
        #if canImport(AlarmKit)
        // WidgetBundleBuilder.buildLimitedAvailability lets an iOS 26 widget sit in this iOS 18 bundle.
        if #available(iOS 26.0, *) {
            AtlasAlarmLiveActivity()
        }
        #endif
    }
}

/// The tick boxes and the Talk control run intents from AtlasUI; App Intents finds them through this package.
struct AtlasWidgetsIntentsPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [AtlasUIIntentsPackage.self] }
}
