// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PIChat",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "PIChat", targets: ["PIChat"]),
        .executable(name: "PiChatCLI", targets: ["PiChatCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/gonzalezreal/textual", from: "0.3.1")
    ],
    targets: [
        .target(
            name: "PIChat",
            dependencies: [
                .product(name: "Textual", package: "textual")
            ],
            path: "Sources/PiChat",
            exclude: ["App", "UI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "PiChatCLI",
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
            name: "PiChatIntegrationTests",
            dependencies: ["PIChat"],
            path: "Tests/PiChatIntegrationTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
