// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "PiChat",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "PiChat", targets: ["PiChat"]),
        .executable(name: "PiChatCLI", targets: ["PiChatCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/gonzalezreal/textual", from: "0.3.1")
    ],
    targets: [
        .target(
            name: "PiChat",
            dependencies: [],
            path: "Sources/PiChat",
            exclude: ["App", "UI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "PiChatCLI",
            dependencies: ["PiChat"],
            path: "Sources/PiChatCLI",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "PiChatTests",
            dependencies: [
                "PiChat",
                .product(name: "Textual", package: "textual")
            ],
            path: "Tests/PiChatTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "PiChatIntegrationTests",
            dependencies: ["PiChat"],
            path: "Tests/PiChatIntegrationTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
