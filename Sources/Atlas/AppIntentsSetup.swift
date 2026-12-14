// AppIntentsSetup.swift
// The App Intents (Talk, Ask, Add a to-do, Save, Tick) live in the AtlasUI library. App Intents finds intents outside
// the app target through this package, which includes AtlasUI's.

import AppIntents
import AtlasUI

struct AtlasAppIntentsPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [AtlasUIIntentsPackage.self] }
}
