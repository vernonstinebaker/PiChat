import Foundation
@testable import PiChat
import Testing

struct ProjectContextTests {
    @Test func `build system prompt includes workspace context`() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let readmeURL = tmpDir.appendingPathComponent("README.md")
        try "This is the README".write(to: readmeURL, atomically: true, encoding: .utf8)

        let prompt = ProjectContext.buildSystemPrompt(base: "You are helpful.", projectPath: tmpDir.path)

        #expect(prompt.contains("Project folder:"))
        #expect(!prompt.contains("This is the README"))
    }

    @Test func `build system prompt is stable after mutating project files`() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let readmeURL = tmpDir.appendingPathComponent("README.md")
        try "first".write(to: readmeURL, atomically: true, encoding: .utf8)
        let before = ProjectContext.buildSystemPrompt(base: "You are helpful.", projectPath: tmpDir.path)
        try "second body that must not appear".write(to: readmeURL, atomically: true, encoding: .utf8)
        let after = ProjectContext.buildSystemPrompt(base: "You are helpful.", projectPath: tmpDir.path)
        #expect(before == after)
        #expect(!after.contains("second body that must not appear"))
    }

    @Test func `build system prompt omits context for missing directory`() {
        let prompt = ProjectContext.buildSystemPrompt(base: "You are helpful.", projectPath: "/nonexistent/path")

        #expect(prompt.contains("Project folder: /nonexistent/path"))
        #expect(!prompt.contains("README.md"))
    }

    @Test func `build system prompt includes runtime line but no project folder when no project path`() {
        let prompt = ProjectContext.buildSystemPrompt(base: "You are helpful.", projectPath: nil)

        #expect(prompt.contains("You are helpful."))
        #expect(prompt.contains("Runtime: PiChat agent on"))
        #expect(!prompt.contains("Project folder:"))
    }
}
