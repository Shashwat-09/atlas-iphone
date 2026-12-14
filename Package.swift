// swift-tools-version: 6.0
// Atlas for iPhone. Built on Windows with xtool (through WSL) and put on the iPhone by cable: see README.md.
// AtlasKit (pure Swift, no Apple screens) is its own package so its tests run anywhere with `swift test`.
import PackageDescription

let package = Package(
    name: "Atlas",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "Atlas", targets: ["Atlas"]),
        .library(name: "AtlasWidgets", targets: ["AtlasWidgets"]),
        .library(name: "AtlasShare", targets: ["AtlasShare"]),
    ],
    dependencies: [
        .package(path: "AtlasKit"),
    ],
    targets: [
        // Shared by the app and its two extensions: the four themes, Atlas's eyes, haptics, the App Group store,
        // the Live Activity types and the App Intents.
        // AlarmKit (iOS 26, "Ring like an alarm") is linked weakly, so the app and its extensions still open on iOS 18-25.
        // Needs an iOS 26 SDK (Xcode 26 or newer).
        .target(name: "AtlasUI", dependencies: [.product(name: "AtlasKit", package: "AtlasKit")],
                linkerSettings: [.unsafeFlags(["-Xlinker", "-weak_framework", "-Xlinker", "AlarmKit"])]),
        .target(name: "Atlas", dependencies: ["AtlasUI", .product(name: "AtlasKit", package: "AtlasKit")]),
        // Widgets, the Live Activities (Dynamic Island and Lock Screen) and the Control Center control.
        // xtool links extensions with `-e _NSExtensionMain`, which calls the @main WidgetBundle's `main`, but nothing
        // else references `main`, so the linker strips it and the widgets never appear (xtool issue #313).
        // `-u _main` keeps it. Harmless once xtool keeps it itself.
        .target(name: "AtlasWidgets", dependencies: ["AtlasUI", .product(name: "AtlasKit", package: "AtlasKit")],
                linkerSettings: [.unsafeFlags(["-Xlinker", "-u", "-Xlinker", "_main"])]),
        // "Save to Atlas" in the Share Sheet.
        .target(name: "AtlasShare", dependencies: ["AtlasUI", .product(name: "AtlasKit", package: "AtlasKit")]),
    ],
    swiftLanguageModes: [.v5]
)
