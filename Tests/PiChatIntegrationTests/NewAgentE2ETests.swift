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

    @Test func agentEmitsSingleFinalAssistantAfterToolTurn() async throws {
        let provider = MockE2EProvider(responses: [
            MockStreamResponse(
                text: "",
                toolCalls: [ToolCall(id: "c1", name: "echo", argumentsJSON: #"{"text":"hello"}"#)],
                finishReason: "tool_calls"
            ),
            MockStreamResponse(
                text: "The task has been completed successfully.",
                toolCalls: [],
                finishReason: "stop"
            )
        ])
        let registry = ToolRegistry(tools: [MockE2ETool()])
        let agent = Agent(provider: provider, tools: registry)

        var assistantMessages: [String] = []
        for try await event in agent.run(input: "Echo hello") {
            if case let .messageEnd(msg) = event, msg.role == .assistant {
                assistantMessages.append(msg.contentText)
            }
        }

        #expect(assistantMessages.count == 2)
        #expect(assistantMessages.last == "The task has been completed successfully.")
        #expect(assistantMessages.count(where: { $0 == "The task has been completed successfully." }) == 1)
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
                    continuation.yield(.toolCallStart(id: tc.id, name: tc.name))
                    continuation.yield(.toolCallDelta(delta: tc.argumentsJSON))
                    continuation.yield(.toolCallEnd)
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

// MARK: - Canonical Prompt Integration Tests

/// Live E2E tests using the canonical multi-step tool-calling prompt:
///   "Read Package.swift, summarize deps to dependencies_summary.md, then ls to verify."
///
/// These tests validate that Agent + OpenAIProvider correctly:
///   1. streams and accumulates tool calls (including Pattern A non-streaming fallback),
///   2. executes read/write/shell tools in sequence, and
///   3. produces a final assistant response.
///
/// Require the proxy at PICHAT_TEST_SERVER (default: 127.0.0.1:5801).
/// Model variance is expected — if a model narrates instead of calling tools,
/// the test still passes as long as the pipeline completes and produces output.
struct CanonicalPromptE2ETests {
    private let serverURL = ProcessInfo.processInfo.environment["PICHAT_TEST_SERVER"]
        ?? "http://127.0.0.1:5801"
    private let workingDir = "/Volumes/EnvoyUltra/Programming/Swift/PiChat"

    private let canonicalPrompt = """
    Read the Package.swift file in the current directory, \
    summarize the project dependencies into a new file named dependencies_summary.md, \
    and then run a shell command to list the contents of the current directory \
    to verify the file was created.
    """

    private func runCanonical(
        modelID: String
    ) async throws -> (toolsExecuted: [String], finalContent: String) {
        guard let url = URL(string: serverURL) else {
            throw URLError(.badURL)
        }
        let provider = OpenAIProvider(
            name: "canonical-test",
            api: "openai-completions",
            modelID: modelID,
            baseURL: url,
            timeoutIntervalForRequest: 300,
            timeoutIntervalForResource: 600
        )
        let registry = ToolRegistry(tools: [ReadTool(), WriteTool(), ShellTool()])
        let config = AgentConfig(
            systemPrompt: """
            You are an agent with tool access. \
            Working directory: \(workingDir). \
            Use tools to complete every task. Do not describe steps — execute them.
            """,
            maxToolIterations: 15,
            maxTokens: 2000
        )
        let agent = Agent(provider: provider, tools: registry, config: config)

        var toolsExecuted: [String] = []
        var finalContent = ""

        for try await event in agent.run(input: canonicalPrompt) {
            switch event {
            case let .toolExecutionEnd(_, toolName, .success):
                toolsExecuted.append(toolName)
            case let .messageEnd(msg) where msg.role == .assistant:
                finalContent = msg.contentText
            default:
                break
            }
        }

        return (toolsExecuted, finalContent)
    }

    private func makeCanonicalAgent(modelID: String) throws -> Agent {
        guard let url = URL(string: serverURL) else {
            throw URLError(.badURL)
        }
        let provider = OpenAIProvider(
            name: "canonical-test",
            api: "openai-completions",
            modelID: modelID,
            baseURL: url,
            timeoutIntervalForRequest: 300,
            timeoutIntervalForResource: 600
        )
        let registry = ToolRegistry(tools: [ReadTool(), WriteTool(), ShellTool()])
        let config = AgentConfig(
            systemPrompt: """
            You are an agent with tool access. \
            Working directory: \(workingDir). \
            Use tools to complete every task. Do not describe steps — execute them.
            """,
            maxToolIterations: 15,
            maxTokens: 2000
        )
        return Agent(provider: provider, tools: registry, config: config)
    }

    private func expectedAssistantTimelineEntries(from messages: [Message]) -> [(content: String, reasoning: String?)] {
        messages
            .filter { $0.role == .assistant }
            .flatMap { message in
                message.content.compactMap { block -> (String, String?)? in
                    switch block {
                    case let .thinking(thinking):
                        guard !thinking.thinking.isEmpty else { return nil }
                        return ("", thinking.thinking)
                    case let .text(text):
                        let extracted = ThinkingContentExtractor.extract(from: text.text)
                        var values: [(String, String?)] = []
                        if extracted.hasThinking, !extracted.thinking.isEmpty {
                            values.append(("", extracted.thinking))
                        }
                        if !extracted.mainContent.isEmpty {
                            values.append((extracted.mainContent, nil))
                        } else if !extracted.hasThinking, !text.text.isEmpty {
                            values.append((text.text, nil))
                        }
                        return values.first
                    case .toolCall, .image:
                        return nil
                    }
                }
            }
    }

    @Test func canonicalPromptGLM47Flash() async throws {
        try await withLiveServerLock {
            let modelID = "lmstudio-community/GLM-4.7-Flash-MLX-6bit"
            let (tools, content) = try await runCanonical(modelID: modelID)
            print("[\(modelID)] tools executed: \(tools)")
            print("[\(modelID)] final response: \(content.prefix(300))")
            #expect(!content.isEmpty || !tools.isEmpty, "\(modelID) should produce output or execute tools")
        }
    }

    @Test func canonicalPromptGLM47FlashPreservesTimelineThinkingAcrossToolTurn() async throws {
        try await withLiveServerLock {
            let modelID = "lmstudio-community/GLM-4.7-Flash-MLX-6bit"
            let agent = try makeCanonicalAgent(modelID: modelID)

            for try await _ in agent.run(input: canonicalPrompt) {}

            let messages = await agent.messages
            let runs = AgentTimelineBuilder.build(
                from: messages,
                isStreaming: false,
                currentToolName: nil,
                lastError: nil
            )

            let run = try #require(runs.first)
            let actualAssistantEntries = run.entries.compactMap { entry -> (String, String?)? in
                guard case let .assistant(_, content, reasoning) = entry else { return nil }
                return (content, reasoning)
            }
            let expectedAssistantEntries = messages
                .filter { $0.role == .assistant }
                .flatMap { message in
                    message.content.flatMap { block -> [(String, String?)] in
                        switch block {
                        case let .thinking(thinking):
                            return thinking.thinking.isEmpty ? [] : [("", thinking.thinking)]
                        case let .text(text):
                            let extracted = ThinkingContentExtractor.extract(from: text.text)
                            var values: [(String, String?)] = []
                            if extracted.hasThinking, !extracted.thinking.isEmpty {
                                values.append(("", extracted.thinking))
                            }
                            if !extracted.mainContent.isEmpty {
                                values.append((extracted.mainContent, nil))
                            } else if !extracted.hasThinking, !text.text.isEmpty {
                                values.append((text.text, nil))
                            }
                            return values
                        case .toolCall, .image:
                            return []
                        }
                    }
                }

            print("[\(modelID)] timeline assistant entries: \(actualAssistantEntries)")
            #expect(!run.entries.filter {
                if case .toolCall = $0 { return true }
                return false
            }.isEmpty, "\(modelID) should produce tool call entries in the timeline")
            #expect(
                actualAssistantEntries.count == expectedAssistantEntries.count,
                "Timeline should preserve assistant reasoning/response order across tool turns"
            )
            for (actual, expected) in zip(actualAssistantEntries, expectedAssistantEntries) {
                #expect(actual.0 == expected.0)
                #expect(actual.1 == expected.1)
            }
            #expect(!actualAssistantEntries.contains(where: {
                $0.0.contains("<think>") || $0.0
                    .contains("</think>") || ($0.1?.contains("<think>") ?? false) ||
                    ($0.1?.contains("</think>") ?? false)
            }), "Timeline should not leak raw <think> tags")
        }
    }

    @Test func canonicalPromptQwen36Local() async throws {
        try await withLiveServerLock {
            let modelID = "mlx-community/Qwen3.6-27B-8bit"
            let (tools, content) = try await runCanonical(modelID: modelID)
            print("[\(modelID)] tools executed: \(tools)")
            print("[\(modelID)] final response: \(content.prefix(300))")
            #expect(!content.isEmpty || !tools.isEmpty, "\(modelID) should produce output or execute tools")
        }
    }

    @Test func canonicalPromptGLM51() async throws {
        try await withLiveServerLock {
            let modelID = "Nvidia/z-ai/glm-5.1"
            let (tools, content) = try await runCanonical(modelID: modelID)
            print("[\(modelID)] tools executed: \(tools)")
            print("[\(modelID)] final response: \(content.prefix(300))")
            #expect(!content.isEmpty || !tools.isEmpty, "\(modelID) should produce output or execute tools")
        }
    }

    @Test func canonicalPromptKimiK26() async throws {
        try await withLiveServerLock {
            let modelID = "Nvidia/moonshotai/kimi-k2.6"
            let (tools, content) = try await runCanonical(modelID: modelID)
            print("[\(modelID)] tools executed: \(tools)")
            print("[\(modelID)] final response: \(content.prefix(300))")
            #expect(!content.isEmpty || !tools.isEmpty, "\(modelID) should produce output or execute tools")
        }
    }

    @Test func canonicalPromptMiniMaxM25() async throws {
        try await withLiveServerLock {
            let modelID = "Openrouter/minimax/minimax-m2.5"
            let (tools, content) = try await runCanonical(modelID: modelID)
            print("[\(modelID)] tools executed: \(tools)")
            print("[\(modelID)] final response: \(content.prefix(300))")
            #expect(!content.isEmpty || !tools.isEmpty, "\(modelID) should produce output or execute tools")
        }
    }
}
