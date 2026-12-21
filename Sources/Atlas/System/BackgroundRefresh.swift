import Foundation
import BackgroundTasks
import AtlasKit
import AtlasUI

/// The refresh iOS runs now and then while the app is closed ("atlas.refresh", listed in Atlas-Info.plist).
/// iOS decides how often (about every 30 to 60 minutes at best, and not at all if the phone is in Low Power Mode or
/// the app is rarely used). Reminders already set keep ringing either way.
enum BackgroundRefresh {
    static let identifier = "atlas.refresh"

    /// Call once at launch, before the app finishes starting.
    static func register() {
        _ = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            Task { @MainActor in
                await BackgroundRefresh.handle(task)
            }
        }
    }

    /// Asks iOS for the next refresh in 30 minutes or later. Fine to call often.
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    @MainActor
    private static func handle(_ task: BGTask) async {
        schedule() // the next one
        let work = Task { @MainActor () -> Bool in
            await LiveSystem.sweep()
            let ok = await ReminderSync.run()
            if let account = SharedStore.loadAccount() {
                _ = await ShareQueue.flush(account: account)
                await ProjectOutbox.shared.flush(account: account)
            }
            return ok
        }
        task.expirationHandler = { work.cancel() }
        let ok = await work.value
        task.setTaskCompleted(success: ok)
    }
}
