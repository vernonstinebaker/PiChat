import Foundation
@testable import PiChat
import Testing

struct PackageManifestTests {
    @Test func `swift package keeps PiChat library target UI free`() throws {
        let packageURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Package.swift")
        let manifest = try String(contentsOf: packageURL, encoding: .utf8)

        #expect(manifest.contains("platforms: [.macOS(.v26)]"))
        #expect(manifest.contains(#"name: "PiChat""#))
        #expect(manifest.contains("dependencies: [],\n            path: \"Sources/PiChat\""))
        #expect(manifest.contains(#".product(name: "Textual", package: "textual")"#))
    }
}

struct PiChatDefaultsTests {
    @Test func `local base URL matches the documented string`() {
        #expect(PiChatDefaults.localBaseURL.absoluteString == PiChatDefaults.localBaseURLString)
    }
}
