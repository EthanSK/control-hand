// swift-tools-version: 6.2
// Swift package for Control Hand. scripts/build.sh assembles the ControlHand executable into
// build.noindex/Control Hand.app, and scripts/test.sh runs the ControlHandCore unit tests.
// The pure pinch and pointer logic lives in ControlHandCore so it can be tested without a
// camera, Vision or the system pointer. Swift 5 mode keeps the AVFoundation delegate simple. — Claude Opus 5.5
import PackageDescription

let package = Package(
    name: "ControlHand",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.10.1"),
    ],
    targets: [
        .target(name: "ControlHandCore"),
        .executableTarget(name: "ControlHand", dependencies: [
            "ControlHandCore",
            .product(name: "Sparkle", package: "Sparkle"),
        ]),
        .testTarget(name: "ControlHandCoreTests", dependencies: ["ControlHandCore"]),
        .testTarget(name: "ControlHandTests", dependencies: ["ControlHand"]),
    ],
    swiftLanguageModes: [.v5]
)
