import SwiftUI
import UIKit
import AtlasKit
import AtlasUI

@main
struct AtlasApp: App {
    @UIApplicationDelegateAdaptor(AtlasAppDelegate.self) private var appDelegate
    @State private var model = AtlasModel()
    @State private var router = AppRouter()

    init() {
        SystemHooks.launch()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(router)
                .onOpenURL { router.handle(url: $0) }
        }
    }
}

/// Two moments SwiftUI has no word for: iOS woke Atlas because a talk's upload ended, and the person closes the app
/// while a talk is being recorded.
final class AtlasAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        TalkKeeper.shared.woken(identifier, sleep: completionHandler)
    }

    func applicationWillTerminate(_ application: UIApplication) {
        TalkRecorder.shared.appIsClosing()
    }
}
