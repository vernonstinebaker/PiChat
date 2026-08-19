import Foundation
@testable import PiChat
import Testing

struct ShellToolTests {
    @Test func `path augmentation prepends user entries`() {
        let existing = ["PATH": "/usr/bin:/bin"]
        let augmented = ShellTool.buildEnvironment(
            existing: existing,
            additionalPathEntries: ["/opt/homebrew/bin", "$HOME/bin"]
        )
        #expect(augmented["PATH"] == "/opt/homebrew/bin:$HOME/bin:/usr/bin:/bin")
    }

    @Test func `path augmentation handles empty additional paths`() {
        let existing = ["PATH": "/usr/bin:/bin"]
        let augmented = ShellTool.buildEnvironment(
            existing: existing,
            additionalPathEntries: []
        )
        #expect(augmented["PATH"] == "/usr/bin:/bin")
    }

    @Test func `path augmentation handles missing PATH`() {
        let existing: [String: String] = [:]
        let augmented = ShellTool.buildEnvironment(
            existing: existing,
            additionalPathEntries: ["/usr/local/bin"]
        )
        #expect(augmented["PATH"] == "/usr/local/bin:/usr/bin:/bin")
    }

    @Test func `cancelling shell tool terminates running process`() async {
        let tool = ShellTool()
        let call = ToolCall(
            id: "sleep",
            name: "shell",
            argumentsJSON: #"{"command":"sleep 5"}"#
        )
        let start = Date()
        let task = Task {
            try await tool.execute(call)
        }

        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()

        do {
            _ = try await task.value
            Issue.record("Expected shell tool cancellation to throw")
        } catch {
            #expect(error.localizedDescription.contains("aborted"))
        }

        #expect(Date().timeIntervalSince(start) < 1.0)
    }

    @Test
    func `shell tool drains large output without blocking`() async throws {
        let tool = ShellTool()
        let call = ToolCall(
            id: "large-output",
            name: "shell",
            argumentsJSON: #"{"command":"yes output-line | head -n 20000"}"#
        )
        let start = Date()

        let result = try await tool.execute(call)

        #expect(result.contains("output-line"))
        #expect(Date().timeIntervalSince(start) < 2.0)
    }

    @Test func `echo after short sleep returns stdout`() async throws {
        let result = try await ShellTool().execute(
            ToolCall(id: "echo", name: "shell", argumentsJSON: #"{"command":"sleep 0.2; echo hi"}"#)
        )
        #expect(result.contains("hi"))
    }

    @Test func `timeoutSeconds kills long command`() async throws {
        let start = Date()
        let result = try await ShellTool().execute(
            ToolCall(
                id: "timeout",
                name: "shell",
                argumentsJSON: #"{"command":"sleep 10","timeoutSeconds":1}"#
            )
        )
        #expect(result.contains("timed out after 1s"))
        #expect(Date().timeIntervalSince(start) < 3.0)
    }

    @Test func `sources no longer call waitUntilExit`() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/PiChat")
        var found = false
        if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let file as URL in enumerator where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                if text.contains("waitUntilExit") {
                    found = true
                    break
                }
            }
        }
        #expect(!found)
    }
}
