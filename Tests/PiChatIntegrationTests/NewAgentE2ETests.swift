import Foundation
@testable import PIChat
import Testing

struct NewAgentE2ETests {
    @Test func agentFullPipelineWithMockProvider() async throws {
        let provider = MockE2EProvider(responses: [
            MockStreamResponse(
                text: "",
                toolCalls: [ToolCall(id: "c1", name: "read", argumentsJSON: #"{"filePath":"/tmp/test.txt"}"#)],
                finishReason: "tool_calls"
            ),
            MockStreamResponse(
                text: "The file contains: hello",
                toolCalls: [],
                finishReason: "stop"
            )
        ])
        let registry = ToolRegistry(tools: [MockE2ETool()])
        let agent = Agent(provider: provider, tools: registry)

        var messages: [Message] = []
        for try await event in agent.run(input: "Read the file") {
            if case let .messageEnd(msg) = event {
                messages.append(msg)
            }
        }

        let assistantMsgs = messages.filter { $0.role == .assistant }
        #expect(!assistantMsgs.isEmpty)
        let lastAssistant = assistantMsgs.last
        #expect(lastAssistant?.contentText.contains("hello") == true)
    }

    @Test func agentToolExecutionLoop() async throws {
        let provider = MockE2EProvider(responses: [
            MockStreamResponse(
                text: "",
                toolCalls: [ToolCall(id: "c1", name: "echo", argumentsJSON: #"{"text":"hello"}"#)],
                finishReason: "tool_calls"
            ),
            MockStreamResponse(
                text: "Tool result was: hello",
                toolCalls: [],
                finishReason: "stop"
            )
        ])
        let registry = ToolRegistry(tools: [MockE2ETool()])
        let agent = Agent(provider: provider, tools: registry)

        var toolCalls: [String] = []
        var finalContent = ""

        for try await event in agent.run(input: "Echo hello") {
            switch event {
            case let .toolExecutionStart(_, name):
                toolCalls.append(name)
            case let .messageEnd(msg):
                if msg.role == .assistant {
                    finalContent += msg.contentText
                }
            default:
                break
            }
        }

        #expect(toolCalls.count == 1)
        #expect(toolCalls[0] == "echo")
        #expect(finalContent.contains("hello"))
    }

    @Test func agentStreamsLifecycleEvents() async throws {
        let provider = MockE2EProvider(responses: [
            MockStreamResponse(text: "Hello", toolCalls: [], finishReason: "stop")
        ])
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)

        var sawStart = false
        var sawEnd = false

        for try await event in agent.run(input: "Hi") {
            switch event {
            case .agentStart: sawStart = true
            case .agentEnd: sawEnd = true
            default: break
            }
        }

        #expect(sawStart)
        #expect(sawEnd)
    }

    @Test func agentHandlesToolError() async throws {
        let provider = MockE2EProvider(responses: [
            MockStreamResponse(
                text: "",
                toolCalls: [ToolCall(id: "c1", name: "failing_tool", argumentsJSON: "{}")],
                finishReason: "tool_calls"
            ),
            MockStreamResponse(
                text: "Completed after error",
                toolCalls: [],
                finishReason: "stop"
            )
        ])
        let registry = ToolRegistry(tools: [MockE2ETool()])
        let agent = Agent(provider: provider, tools: registry)

        var toolErrors = 0
        for try await event in agent.run(input: "Test failure") {
            if case .toolExecutionEnd(_, _, .failure) = event {
                toolErrors += 1
            }
        }

        #expect(toolErrors == 1)
    }

    @Test func agentAbortCancelsStream() async throws {
        let provider = MockE2EProvider(responses: [
            MockStreamResponse(text: "Starting...", toolCalls: [], finishReason: "stop")
        ])
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let abort = AbortSignal()

        let task = Task {
            var events: [AgentEvent] = []
            for try await event in agent.run(input: "Hi", abort: abort) {
                events.append(event)
            }
            return events
        }

        abort.abort()
        let events = try await task.value
        #expect(events.contains(where: { if case .agentEnd = $0 { return true }
            return false
        }))
    }
}

// MARK: - Mock Provider for E2E Tests

private struct MockStreamResponse {
    var text: String
    var toolCalls: [ToolCall]
    var finishReason: String
}

private actor MockE2EState {
    var remaining: [MockStreamResponse]

    init(responses: [MockStreamResponse]) {
        remaining = responses
    }

    func pop() -> MockStreamResponse? {
        guard !remaining.isEmpty else { return nil }
        return remaining.removeFirst()
    }
}

private struct MockE2EProvider: Provider {
    let name = "mock-e2e"
    let api = "mock"
    let modelID = "mock-model"
    let state: MockE2EState

    init(responses: [MockStreamResponse]) {
        state = MockE2EState(responses: responses)
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let resp = await state.pop()
                continuation.yield(.start)
                guard let resp else {
                    continuation.yield(.done(finishReason: .stop))
                    continuation.finish()
                    return
                }
                if !resp.text.isEmpty {
                    continuation.yield(.textDelta(resp.text))
                }
                for tc in resp.toolCalls {
                    continuation.yield(.toolCallStart(index: 0, id: tc.id, name: tc.name))
                    continuation.yield(.toolCallDelta(index: 0, delta: tc.argumentsJSON))
                    continuation.yield(.toolCallEnd(index: 0))
                }
                let reason: FinishReason = resp.finishReason == "tool_calls" ? .toolCalls : .stop
                continuation.yield(.done(finishReason: reason))
                continuation.finish()
            }
        }
    }
}

// MARK: - Mock Tool for E2E Tests

private final class MockE2ETool: Tool {
    let definition = ToolDefinition(
        name: "echo",
        description: "Echo text back",
        inputSchema: ["text": .string("string")]
    )

    func execute(_ toolCall: ToolCall) async throws -> String {
        let args = try JSONDecoder().decode([String: String].self, from: Data(toolCall.argumentsJSON.utf8))
        return "Echo: \(args["text"] ?? "")"
    }
}
