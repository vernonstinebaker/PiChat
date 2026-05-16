// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PIChat",
    platforms: [.macOS(.v15), .iOS(.v18), .linux()],
    products: [
        .library(name: "PIChat", targets: ["PIChat"]),
        .executable(name: "PIChatCLI", targets: ["PIChatCLI"])
    ],
    targets: [
        .target(
            name: "PIChat",
            path: "Sources/PiChat",
            exclude: ["App/PiChatApp.swift"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "PIChatCLI",
            dependencies: ["PIChat"],
            path: "Sources/PiChatCLI",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "PIChatTests",
            dependencies: ["PIChat"],
            path: "Tests/PiChatTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "PIChatIntegrationTests",
            dependencies: ["PIChat"],
            path: "Tests/PiChatIntegrationTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
