import Foundation
import AtlasKit
import AtlasUI

/// The phone-wide parts hook in here. The shell calls SystemHooks at these moments; SystemHooks passes each call on
/// to RemindersSystem (reminders, notifications, AlarmKit, background refresh, the share queue) and LiveSystem
/// (Live Activities, widgets, controls), and to the talks (recording and sending).
@MainActor
enum SystemHooks {
    /// Once, from AtlasApp.init (register background tasks, notification categories, the notification delegate).
    static func launch() {
        RemindersSystem.launch()
        LiveSystem.launch()
        TalkStop.action = {
            TalkRecorder.shared.stop()
            TalkIsland.sweep()
        }
        TalkIsland.sweep()
        TalkKeeper.shared.launch()
    }

    /// Each time the app comes to the front.
    static func becameActive(model: AtlasModel) {
        RemindersSystem.becameActive(model: model)
        LiveSystem.becameActive(model: model)
        TalkRecorder.shared.cameToFront()
        TalkKeeper.shared.cameToFront()
        if model.online { Task { await TalkKeeper.shared.hurry() } }
    }

    /// When the app goes to the background.
    static func wentToBackground(model: AtlasModel) {
        RemindersSystem.wentToBackground(model: model)
        LiveSystem.wentToBackground(model: model)
    }

    /// The laptop can't be reached: the phone is connecting again, or the laptop is off.
    static func laptopAway(model: AtlasModel) {
        LiveSystem.laptopAway(model: model)
    }

    /// After sign-in, or when a saved session starts at launch.
    static func signedIn(model: AtlasModel) {
        RemindersSystem.signedIn(model: model)
        LiveSystem.signedIn(model: model)
    }

    /// After sign-out.
    static func signedOut() {
        RemindersSystem.signedOut()
        LiveSystem.signedOut()
    }
}
