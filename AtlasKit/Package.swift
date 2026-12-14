// swift-tools-version: 6.0
// The parts of Atlas for iPhone that need no Apple screens: the laptop link, the data it sends, and the reminder
// rules. Builds and tests on Linux and Windows too: `cd apps/iphone/AtlasKit && swift test`.
import PackageDescription

let package = Package(
    name: "AtlasKit",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "AtlasKit", targets: ["AtlasKit"])],
    targets: [
        .target(name: "AtlasKit"),
        .testTarget(name: "AtlasKitTests", dependencies: ["AtlasKit"]),
    ],
    swiftLanguageModes: [.v5]
)
