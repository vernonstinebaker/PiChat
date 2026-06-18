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
}
