// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ZeroBrowser",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ZeroBrowser", targets: ["ZeroBrowser"]),
        .library(name: "AgentCore", targets: ["AgentCore"]),
    ],
    targets: [
        .target(name: "AgentCore"),
        .executableTarget(
            name: "ZeroBrowser",
            dependencies: ["AgentCore"],
            resources: [.copy("Resources/blocklist.json"), .copy("Resources/snapshot.js")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "AgentCoreTests", dependencies: ["AgentCore"]),
    ]
)
