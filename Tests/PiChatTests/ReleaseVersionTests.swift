import Foundation
@testable import PiChat
import Testing

struct ReleaseVersionTests {
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    @Test func `info plist keeps placeholder version for git injection`() throws {
        let plist = NSDictionary(contentsOf: repoRoot.appendingPathComponent("App/Resources/Info.plist"))
        #expect(plist?["CFBundleShortVersionString"] as? String == "1.0")
        #expect(plist?["CFBundleVersion"] as? String == "1")
    }

    @Test func `project injects git tag and commit into the built app`() throws {
        let yaml = try String(
            contentsOf: repoRoot.appendingPathComponent("PiChat.xcodeproj/project.xcproj"),
            encoding: .utf8
        )
        #expect(yaml.contains("Inject Git Version"))
        #expect(yaml.contains("describe --tags --abbrev=0 --match 'v[0-9]*'"))
        #expect(yaml.contains("Set :CFBundleShortVersionString"))
        #expect(yaml.contains("Set :CFBundleVersion"))
        #expect(yaml.contains("rev-parse --short HEAD"))
    }

    @Test func `check version script exists and is executable`() {
        let script = repoRoot.appendingPathComponent("Scripts/check_version.sh")
        #expect(FileManager.default.fileExists(atPath: script.path))
        #expect(FileManager.default.isExecutableFile(atPath: script.path))
    }
}
