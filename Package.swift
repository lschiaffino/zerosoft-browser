// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ZeroBrowser",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ZeroBrowser", targets: ["ZeroBrowser"]),
        .library(name: "AgentCore", targets: ["AgentCore"]),
        .library(name: "BrowserCore", targets: ["BrowserCore"]),
    ],
    targets: [
        .target(name: "AgentCore"),
        // Pure, UI-free browser logic (tab policies, bench report) so it can be unit-tested.
        .target(name: "BrowserCore"),
        .executableTarget(
            name: "ZeroBrowser",
            dependencies: ["AgentCore", "BrowserCore"],
            resources: [.copy("Resources/blocklist.json"), .copy("Resources/snapshot.js"), .copy("Resources/find.js")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "AgentCoreTests", dependencies: ["AgentCore"]),
        .testTarget(name: "BrowserCoreTests", dependencies: ["BrowserCore"]),
    ]
)
