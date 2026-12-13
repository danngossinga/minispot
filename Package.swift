// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "minispot",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MinispotCore"),
        .executableTarget(
            name: "Minispot",
            dependencies: ["MinispotCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "MinispotCoreTests", dependencies: ["MinispotCore"]),
    ]
)
