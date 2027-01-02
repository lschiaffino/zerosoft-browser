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
            exclude: ["Info.plist"],
            resources: [.copy("Resources/blocklist.json"), .copy("Resources/easyprivacy.txt"), .copy("Resources/easylist.txt"),.copy("Resources/snapshot.js"), .copy("Resources/find.js"),
                        .copy("Resources/visible.js"), .copy("Resources/reader.js"), .copy("Resources/hide.js")],
            swiftSettings: [.swiftLanguageMode(.v5)],
            // Camera/microphone usage strings: without them WebKit hides
            // navigator.mediaDevices and no video call works.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                                           "-Xlinker", Context.packageDirectory + "/Sources/ZeroBrowser/Info.plist"])]
        ),
        .testTarget(name: "AgentCoreTests", dependencies: ["AgentCore"]),
        .testTarget(name: "BrowserCoreTests", dependencies: ["BrowserCore"]),
    ]
)
