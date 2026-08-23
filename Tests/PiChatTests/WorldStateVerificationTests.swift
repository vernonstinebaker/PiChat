import Foundation
@testable import PiChat
import Testing

struct WorldStateVerificationTests {
    @Test func `write tool creates the file on disk`() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let provider = ScriptedToolThenStopProvider(
            toolCall: ToolCall(
                id: "w1",
                name: "write",
                argumentsJSON: #"{"filePath":"hello.txt","content":"hi"}"#
            )
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [WriteTool(workingDirectory: dir.path)]),
            config: AgentConfig(maxToolIterations: 4)
        )
        for try await _ in agent.run(input: "Write hello.txt") {}

        let url = dir.appendingPathComponent("hello.txt")
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try String(contentsOf: url, encoding: .utf8) == "hi")
    }

    @Test func `assistant self report does not create the file`() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let provider = TextResponseProvider(responseText: "Done. hello.txt written.")
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [WriteTool(workingDirectory: dir.path)])
        )
        for try await _ in agent.run(input: "Write hello.txt") {}

        let url = dir.appendingPathComponent("hello.txt")
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}

final class ScriptedToolThenStopProvider: Provider, @unchecked Sendable {
    let name = "scripted-write"
    let modelID = "mock"
    private let toolCall: ToolCall
    private let state = Locked(0)

    init(toolCall: ToolCall) {
        self.toolCall = toolCall
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let turn = await state.next()
                continuation.yield(.start)
                if turn == 1 {
                    continuation.yield(.toolCallStart(id: toolCall.id, name: toolCall.name))
                    continuation.yield(.toolCallDelta(delta: toolCall.argumentsJSON))
                    continuation.yield(.toolCallEnd)
                    continuation.yield(.done(finishReason: .toolCalls))
                } else {
                    continuation.yield(.done(finishReason: .stop))
                }
                continuation.finish()
            }
        }
    }
}
