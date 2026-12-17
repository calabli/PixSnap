// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PixSnap",
    platforms: [.macOS(.v14)],
    targets: [
        // Platform-independent logic and data models (geometry, annotations, history, timelines…),
        // kept free of AppKit so it can be shared with a future Windows build.
        .target(name: "PixSnapCore"),
        // Core Graphics / Core Image drawing: annotations, 美化, translation, recording finish, guides.
        .target(name: "PixSnapRender", dependencies: ["PixSnapCore"]),
        .executableTarget(name: "PixSnap", dependencies: ["PixSnapCore", "PixSnapRender"]),
        .testTarget(name: "PixSnapCoreTests", dependencies: ["PixSnapCore"]),
        .testTarget(name: "PixSnapRenderTests", dependencies: ["PixSnapRender"]),
    ],
    swiftLanguageModes: [.v5]
)
