import Foundation
@testable import PIChat
import Testing

struct ProjectContextTests {
    @Test func buildSystemPromptIncludesWorkspaceContext() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let readmeURL = tmpDir.appendingPathComponent("README.md")
        try "This is the README".write(to: readmeURL, atomically: true, encoding: .utf8)

        let prompt = ProjectContext.buildSystemPrompt(base: "You are helpful.", projectPath: tmpDir.path)

        #expect(prompt.contains("Project folder:"))
        #expect(prompt.contains("README.md"))
        #expect(prompt.contains("This is the README"))
    }

    @Test func buildSystemPromptOmitsContextForMissingDirectory() {
        let prompt = ProjectContext.buildSystemPrompt(base: "You are helpful.", projectPath: "/nonexistent/path")

        #expect(prompt.contains("Project folder: /nonexistent/path"))
        #expect(!prompt.contains("README.md"))
    }

    @Test func buildSystemPromptReturnsBaseWhenNoProjectPath() {
        let prompt = ProjectContext.buildSystemPrompt(base: "You are helpful.", projectPath: nil)

        #expect(prompt == "You are helpful.")
    }
}
