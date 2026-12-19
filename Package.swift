// swift-tools-version: 6.0
import PackageDescription

/// Data races are warned about as in Swift 6's language mode.
let settings: [SwiftSetting] = [.enableExperimentalFeature("StrictConcurrency")]

let package = Package(
    name: "PixSnap",
    platforms: [.macOS(.v14)],
    targets: [
        // Platform-independent logic and data models (geometry, annotations, history, timelines…),
        // kept free of AppKit so it can be shared with a future Windows build.
        .target(name: "PixSnapCore", swiftSettings: settings),
        // Core Graphics / Core Image drawing: annotations, 美化, translation, recording finish, guides.
        .target(name: "PixSnapRender", dependencies: ["PixSnapCore"], swiftSettings: settings),
        .executableTarget(name: "PixSnap", dependencies: ["PixSnapCore", "PixSnapRender"], swiftSettings: settings),
        .testTarget(name: "PixSnapTests", dependencies: ["PixSnap"]),
        .testTarget(name: "PixSnapCoreTests", dependencies: ["PixSnapCore"]),
        .testTarget(name: "PixSnapRenderTests", dependencies: ["PixSnapRender"]),
    ],
    swiftLanguageModes: [.v5]
)
