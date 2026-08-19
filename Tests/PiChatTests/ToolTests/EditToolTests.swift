import Foundation
@testable import PiChat
import Testing

struct EditToolTests {
    private func write(_ content: String, in directory: URL, name: String = "edit.txt") throws -> URL {
        let url = directory.appendingPathComponent(name)
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func call(path: String, old: String, new: String, replaceAll: Bool? = nil) -> ToolCall {
        var extras = ""
        if let replaceAll {
            extras = #","replaceAll":\#(replaceAll)"#
        }
        return ToolCall(
            id: "edit-1",
            name: "edit",
            argumentsJSON: #"{"filePath":"\#(path)","oldString":"\#(old)","newString":"\#(new)"\#(extras)}"#
        )
    }

    @Test func `replaces a single occurrence`() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try write("hello world", in: dir)
        let result = try await EditTool().execute(call(path: url.path, old: "world", new: "there"))
        #expect(result.contains("1 replacement"))
        #expect(try String(contentsOf: url, encoding: .utf8) == "hello there")
    }

    @Test func `replaceAll handles a thousand hits`() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try write(Array(repeating: "x", count: 1000).joined(separator: ","), in: dir)
        let result = try await EditTool().execute(
            call(path: url.path, old: "x", new: "y", replaceAll: true)
        )
        #expect(result.contains("1000 replacement"))
        #expect(try String(contentsOf: url, encoding: .utf8) == Array(repeating: "y", count: 1000)
            .joined(separator: ","))
    }

    @Test func `replaceAll expanding replacement does not hang`() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try write("a", in: dir)
        let result = try await EditTool().execute(
            call(path: url.path, old: "a", new: "aa", replaceAll: true)
        )
        #expect(result.contains("1 replacement"))
        #expect(try String(contentsOf: url, encoding: .utf8) == "aa")
    }

    @Test func `missing oldString returns error`() async throws {
        let result = try await EditTool().execute(
            ToolCall(id: "e", name: "edit", argumentsJSON: #"{"filePath":"/tmp/x","newString":"n"}"#)
        )
        #expect(result.hasPrefix("Error: missing required arguments"))
    }

    @Test func `empty oldString returns error`() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try write("hello", in: dir)
        let result = try await EditTool().execute(
            call(path: url.path, old: "", new: "x", replaceAll: true)
        )
        #expect(result.lowercased().contains("error"))
        #expect(try String(contentsOf: url, encoding: .utf8) == "hello")
    }
}
