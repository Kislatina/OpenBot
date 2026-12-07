// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OpenBot",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "OpenBotCore",
            targets: ["OpenBotCore"]
        ),
        .executable(
            name: "OpenBotApp",
            targets: ["OpenBotApp"]
        )
    ],
    targets: [
        .target(
            name: "OpenBotCore",
            path: "Sources/OpenBotCore"
        ),
        .executableTarget(
            name: "OpenBotApp",
            dependencies: ["OpenBotCore"],
            path: "Sources/OpenBotApp",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "OpenBotCoreTests",
            dependencies: ["OpenBotCore"],
            path: "Tests/OpenBotCoreTests"
        )
    ]
)
