import SwiftUI
import AtlasKit
import AtlasUI

@main
struct AtlasApp: App {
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
