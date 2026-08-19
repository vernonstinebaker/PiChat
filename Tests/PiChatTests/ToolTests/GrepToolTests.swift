import Foundation
@testable import PiChat
import Testing

struct GrepToolTests {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func call(pattern: String, path: String? = nil, glob: String? = nil) -> ToolCall {
        var object: [String: String] = ["pattern": pattern]
        if let path {
            object["path"] = path
        }
        if let glob {
            object["glob"] = glob
        }
        let data = try? JSONSerialization.data(withJSONObject: object)
        let json = data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return ToolCall(id: "g", name: "grep", argumentsJSON: json)
    }

    @Test func `matches both swift files with line numbers`() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "func a() { /* TODO one */ }\n".write(
            to: dir.appendingPathComponent("A.swift"), atomically: true, encoding: .utf8
        )
        try "// TODO two\nfunc b() {}\n".write(
            to: dir.appendingPathComponent("B.swift"), atomically: true, encoding: .utf8
        )
        let result = try await GrepTool(workingDirectory: dir.path).execute(call(pattern: "TODO"))
        #expect(result.contains("A.swift:1:"))
        #expect(result.contains("B.swift:1:"))
        #expect(result.contains("TODO one"))
        #expect(result.contains("TODO two"))
    }

    @Test func `glob excludes non matching files`() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "TODO in swift\n".write(to: dir.appendingPathComponent("A.swift"), atomically: true, encoding: .utf8)
        try "TODO in markdown\n".write(to: dir.appendingPathComponent("notes.md"), atomically: true, encoding: .utf8)
        let result = try await GrepTool(workingDirectory: dir.path).execute(
            call(pattern: "TODO", glob: "*.md")
        )
        #expect(result.contains("notes.md"))
        #expect(!result.contains("A.swift"))
    }

    @Test func `invalid regex returns error`() async throws {
        let result = try await GrepTool().execute(call(pattern: "("))
        #expect(result.hasPrefix("Error:"))
    }

    @Test func `truncates after 200 matches`() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let body = (1 ... 300).map { "TODO \($0)" }.joined(separator: "\n")
        try body.write(to: dir.appendingPathComponent("many.swift"), atomically: true, encoding: .utf8)
        let result = try await GrepTool(workingDirectory: dir.path).execute(call(pattern: "TODO"))
        #expect(result.contains("… (truncated)"))
        let hits = result.split(separator: "\n").filter { $0.contains("TODO") }
        #expect(hits.count == 200)
    }

    @Test func `missing path uses working directory`() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "alpha TODO beta\n".write(to: dir.appendingPathComponent("hit.swift"), atomically: true, encoding: .utf8)
        let result = try await GrepTool(workingDirectory: dir.path).execute(call(pattern: "TODO"))
        #expect(result.contains("hit.swift"))
    }
}

struct GrepSchedulerTests {
    @Test func `grep batches with read`() {
        let scheduler = ToolScheduler()
        let batches = scheduler.planBatches([
            ToolCall(id: "1", name: "read", argumentsJSON: "{}"),
            ToolCall(id: "2", name: "grep", argumentsJSON: "{}")
        ])
        #expect(batches.count == 1)
        #expect(batches[0].count == 2)
    }

    @Test func `default tools include grep`() {
        let names = ToolRegistry.defaultTools().definitions().map(\.name)
        #expect(names.contains("grep"))
    }
}
