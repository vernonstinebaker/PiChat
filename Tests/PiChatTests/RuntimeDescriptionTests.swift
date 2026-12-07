import Foundation
@testable import PiChat
import Testing

struct RuntimeDescriptionTests {
    private func runtime(
        projectPath: String? = "/tmp/App",
        platform: String = "macOS 26.1"
    ) -> RuntimeDescription {
        RuntimeDescription(
            base: "You are helpful.",
            platform: platform,
            projectPath: projectPath
        )
    }

    @Test func `renders runtime line and project folder with path`() {
        let rendered = runtime(projectPath: "/tmp/App").rendered()

        #expect(rendered.contains("Runtime: PiChat agent on macOS 26.1"))
        #expect(rendered.contains("Project folder: /tmp/App"))
        #expect(rendered.contains("Pass filenames relative to the project folder"))
    }

    @Test func `renders runtime line without project folder when path is nil`() {
        let rendered = runtime(projectPath: nil).rendered()

        #expect(rendered.contains("Runtime: PiChat agent on macOS 26.1"))
        #expect(!rendered.contains("Project folder:"))
    }

    @Test func `render is stable after mutating project files`() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fileURL = tmpDir.appendingPathComponent("README.md")
        try "first".write(to: fileURL, atomically: true, encoding: .utf8)
        let before = runtime(projectPath: tmpDir.path).rendered()
        try "second body that must not appear".write(to: fileURL, atomically: true, encoding: .utf8)
        let after = runtime(projectPath: tmpDir.path).rendered()

        #expect(before == after)
        #expect(!after.contains("second body that must not appear"))
    }

    @Test func `rendered text never contains MCP name separator`() {
        let rendered = runtime(projectPath: "/tmp/App").rendered()

        #expect(!rendered.contains("__"))
    }

    @Test func `trailing slash and dot dot path normalizes like URL path`() {
        let rawPath = "/tmp/App/../App/"
        let rendered = runtime(projectPath: rawPath).rendered()

        #expect(rendered.contains("Project folder: \(URL(fileURLWithPath: rawPath).path)"))
    }

    @Test func `guidance is appended after the project folder block`() {
        var runtime = runtime(projectPath: "/tmp/App")
        runtime.guidance = "Extra guidance."

        let rendered = runtime.rendered()

        let projectIndex = rendered.range(of: "Project folder:")?.lowerBound
        let guidanceIndex = rendered.range(of: "Extra guidance.")?.lowerBound
        #expect(projectIndex != nil)
        #expect(guidanceIndex != nil)
        if let projectIndex, let guidanceIndex {
            #expect(projectIndex < guidanceIndex)
        }
    }
}
