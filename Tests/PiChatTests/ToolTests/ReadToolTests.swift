import Foundation
@testable import PiChat
import Testing

struct ReadToolTests {
    private func makeFile(lines: Int, in directory: URL, name: String = "sample.txt") throws -> URL {
        let url = directory.appendingPathComponent(name)
        let content = (1 ... lines).map { "line\($0)" }.joined(separator: "\n")
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func call(path: String, extra: String = "") -> ToolCall {
        let extras = extra.isEmpty ? "" : ", \(extra)"
        return ToolCall(
            id: "read-1",
            name: "read",
            argumentsJSON: #"{"filePath":"\#(path)"\#(extras)}"#
        )
    }

    @Test func `reads small file in full without header`() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try makeFile(lines: 50, in: dir)
        let result = try await ReadTool().execute(call(path: url.path))
        #expect(!result.contains("[Showing lines"))
        #expect(result.contains("line1"))
        #expect(result.contains("line50"))
        #expect(result.split(separator: "\n").count == 50)
    }

    @Test func `defaults to first 200 lines with header`() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try makeFile(lines: 250, in: dir)
        let result = try await ReadTool().execute(call(path: url.path))
        #expect(result.hasPrefix("[Showing lines 1–200 of 250]"))
        #expect(result.contains("line1"))
        #expect(result.contains("line200"))
        #expect(!result.contains("line201"))
    }

    @Test func `offset and limit select a slice`() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try makeFile(lines: 50, in: dir)
        let result = try await ReadTool().execute(call(path: url.path, extra: #""offset":10,"limit":5"#))
        #expect(result.hasPrefix("[Showing lines 10–14 of 50]"))
        #expect(result.contains("line10"))
        #expect(result.contains("line14"))
        #expect(!result.contains("line9"))
        #expect(!result.contains("line15"))
    }

    @Test func `explicit limit larger than file has no header`() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try makeFile(lines: 50, in: dir)
        let result = try await ReadTool().execute(call(path: url.path, extra: #""limit":100"#))
        #expect(!result.contains("[Showing lines"))
        #expect(result.split(separator: "\n").count == 50)
    }

    @Test func `missing file returns error string`() async throws {
        let result = try await ReadTool().execute(call(path: "/tmp/pichat-does-not-exist-\(UUID().uuidString).txt"))
        #expect(result.hasPrefix("Error reading file:"))
    }

    @Test func `schema includes offset and limit`() {
        let properties = ReadTool().definition.inputSchema["properties"]
        guard case let .object(props) = properties else {
            Issue.record("expected properties object")
            return
        }
        #expect(props["offset"] != nil)
        #expect(props["limit"] != nil)
    }
}
