import Foundation
@testable import PIChat
import Testing

struct MockLLMProvider: LLMProvider {
    let chunks: [ChatStreamChunk]

    func stream(_ request: ChatCompletionRequest) -> AsyncThrowingStream<ChatStreamChunk, Error> {
        AsyncThrowingStream { continuation in
            for chunk in chunks {
                continuation.yield(chunk)
            }
            continuation.finish()
        }
    }
}

final class RetryMockProvider: LLMProvider, @unchecked Sendable {
    var callCount = 0
    let responses: [[ChatStreamChunk]]

    init(responses: [[ChatStreamChunk]]) {
        self.responses = responses
    }

    func stream(_ request: ChatCompletionRequest) -> AsyncThrowingStream<ChatStreamChunk, Error> {
        let idx = min(callCount, responses.count - 1)
        callCount += 1
        return AsyncThrowingStream { continuation in
            for chunk in responses[idx] {
                continuation.yield(chunk)
            }
            continuation.finish()
        }
    }
}

struct AgentServicePipelineTests {
    @Test
    func agentServiceDetectsTextToolCallAndExecutesIt() async throws {
        let echoTool = CustomTool(
            definition: ToolDefinition(name: "echo", description: "Echoes input")
        ) { call in "Echo: \(call.argumentsJSON)" }
        let registry = ToolRegistry(tools: [echoTool])

        let mockProvider = MockLLMProvider(chunks: [
            ChatStreamChunk(deltaContent: "<tool>{\"name\":\"echo\",\"arguments\":{\"text\":\"hello\"}}</tool>")
        ])

        let agent = AgentService(provider: mockProvider, toolRegistry: registry, strategy: XMLToolCallStrategy())
        var messages: [ChatMessage] = [ChatMessage(role: "user", content: "Echo hello")]
        let request = ChatCompletionRequest(model: "test", messages: messages)

        var streamedContent = ""
        var sawToolCall = false
        for try await chunk in agent.stream(request) {
            if let tc = chunk.toolCalls { sawToolCall = true
                #expect(tc[0].name == "echo")
            }
            if let c = chunk.deltaContent {
                streamedContent += c
                if c.hasPrefix("Calling tool:") { sawToolCall = true }
            }
        }

        #expect(sawToolCall, "Agent should detect and execute tool call from text")
        #expect(streamedContent.contains("Calling tool: echo"))
    }

    @Test
    func agentServiceHandlesMultipleToolCalls() async throws {
        let countingTool = CustomTool(
            definition: ToolDefinition(name: "count", description: "Counts")
        ) { _ in "1, 2, 3" }
        let registry = ToolRegistry(tools: [countingTool])

        let mockProvider = MockLLMProvider(chunks: [
            ChatStreamChunk(deltaContent: "One: "),
            ChatStreamChunk(deltaContent: "<tool>{\"name\":\"count\"}</tool>"),
            ChatStreamChunk(deltaContent: " done")
        ])

        let agent = AgentService(provider: mockProvider, toolRegistry: registry, strategy: XMLToolCallStrategy())
        let request = ChatCompletionRequest(model: "test", messages: [ChatMessage(role: "user", content: "Count")])

        var sawToolCall = false
        for try await chunk in agent.stream(request) {
            if chunk.toolCalls != nil { sawToolCall = true }
            if let c = chunk.deltaContent, c.hasPrefix("Calling tool:") { sawToolCall = true }
        }
        #expect(sawToolCall, "Should detect tool call in streamed content")
    }

    @Test
    func agentServiceNoToolsFallsBackToPlainStream() async throws {
        let mockProvider = MockLLMProvider(chunks: [
            ChatStreamChunk(deltaContent: "Hello"),
            ChatStreamChunk(deltaContent: " world!")
        ])
        let agent = AgentService(provider: mockProvider, toolRegistry: ToolRegistry(tools: []))
        let request = ChatCompletionRequest(model: "test", messages: [ChatMessage(role: "user", content: "Hi")])

        var result = ""
        for try await chunk in agent.stream(request) {
            if let c = chunk.deltaContent { result += c }
        }
        #expect(result == "Hello world!")
    }

    @Test
    func nativeToolCallStrategyParsesTextFallback() {
        let strategy = NativeToolCallStrategy()
        let text = "Some text <tool>{\"name\":\"read\",\"filePath\":\"/x\"}</tool> after"

        let calls = strategy.detectText(from: text)
        #expect(calls.count == 1)
        #expect(calls[0].name == "read")

        let stripped = strategy.stripMarkup(from: text)
        #expect(!stripped.contains("<tool>"))
        #expect(stripped.contains("Some text"))
        #expect(stripped.contains("after"))
    }

    @Test
    func glmStrategyParsesGlmFunctionCallFormat() {
        let strategy = GLMToolCallStrategy()
        let text = """
        I'll check the files.
        <|function_call|>{"name":"zsh","arguments":{"command":"ls"}}<|/function_call|>
        The result shows the files.
        """

        let calls = strategy.detectText(from: text)
        #expect(calls.count == 1)
        #expect(calls[0].name == "zsh")

        let stripped = strategy.stripMarkup(from: text)
        #expect(!stripped.contains("<|function_call|>"))
        #expect(stripped.contains("I'll check"))
        #expect(stripped.contains("The result shows"))
    }

    @Test
    func xmlStrategyFullPipelineWithMock() async throws {
        let tool = CustomTool(
            definition: ToolDefinition(name: "search", description: "Searches")
        ) { call in "Found: \(call.argumentsJSON)" }
        let registry = ToolRegistry(tools: [tool])

        let mockProvider = MockLLMProvider(chunks: [
            ChatStreamChunk(deltaContent: "I'll search for that.\n"),
            ChatStreamChunk(deltaContent: "<tool>{\"name\":\"search\",\"arguments\":{\"query\":\"test\"}}</tool>\n"),
            ChatStreamChunk(deltaContent: "Done searching.")
        ])

        let agent = AgentService(provider: mockProvider, toolRegistry: registry, strategy: XMLToolCallStrategy())
        let request = ChatCompletionRequest(
            model: "test",
            messages: [ChatMessage(role: "user", content: "Search test")]
        )

        var finalContent = ""
        var callCount = 0
        for try await chunk in agent.stream(request) {
            if chunk.toolCalls != nil { callCount += 1 }
            if let c = chunk.deltaContent {
                if c.hasPrefix("Calling tool:") { callCount += 1 }
                if !c.contains("<tool>") { finalContent += c }
            }
        }

        #expect(callCount > 0, "Should have detected and called the tool")
        // After tool execution, agent continues loop; mock provider has no more chunks for second turn
        // so the loop should complete with tool call detected
    }

    @Test
    func emptyStrategyDoesNotInjectPrompt() {
        let strategy = NativeToolCallStrategy()
        let tools = [ToolDefinition(name: "x", description: "y")]
        #expect(strategy.buildToolPrompt(tools: tools).isEmpty)
    }

    @Test
    func agentRetriesWhenModelDescribesTools() async throws {
        let tool = CustomTool(
            definition: ToolDefinition(name: "zsh", description: "Run commands")
        ) { _ in "exit code: 0" }
        let registry = ToolRegistry(tools: [tool])

        let mockProvider = RetryMockProvider(responses: [
            [ChatStreamChunk(deltaContent: "I should use the zsh tool to run that command.")],
            [ChatStreamChunk(deltaContent: "<tool>{\"name\":\"zsh\",\"arguments\":{\"command\":\"ls\"}}</tool>")]
        ])

        let agent = AgentService(
            provider: mockProvider,
            toolRegistry: registry,
            strategy: XMLToolCallStrategy(),
            maxRetriesOnDescription: 2
        )
        let request = ChatCompletionRequest(model: "test", messages: [ChatMessage(role: "user", content: "List files")])

        var sawToolCall = false
        for try await chunk in agent.stream(request) {
            if chunk.toolCalls != nil { sawToolCall = true }
            if let c = chunk.deltaContent, c.hasPrefix("Calling tool:") { sawToolCall = true }
        }

        #expect(sawToolCall, "Agent should retry and get tool call after description")
    }

    @Test
    func agentStopsRetryingAfterMaxRetries() async throws {
        let tool = CustomTool(
            definition: ToolDefinition(name: "zsh", description: "Run commands")
        ) { _ in "exit code: 0" }
        let registry = ToolRegistry(tools: [tool])

        let mockProvider = RetryMockProvider(responses: [
            [ChatStreamChunk(deltaContent: "I'll use the zsh tool for that.")],
            [ChatStreamChunk(deltaContent: "Let me think about using zsh.")],
            [ChatStreamChunk(deltaContent: "The zsh tool would be perfect here.")]
        ])

        let agent = AgentService(
            provider: mockProvider,
            toolRegistry: registry,
            strategy: XMLToolCallStrategy(),
            maxRetriesOnDescription: 1
        )
        let request = ChatCompletionRequest(model: "test", messages: [ChatMessage(role: "user", content: "List files")])

        var sawToolCall = false
        for try await chunk in agent.stream(request) {
            if chunk.toolCalls != nil { sawToolCall = true }
            if let c = chunk.deltaContent, c.hasPrefix("Calling tool:") { sawToolCall = true }
        }

        #expect(!sawToolCall, "Agent should stop retrying after max retries reached")
    }

    @Test
    func containsToolDescriptionDetectsToolMentions() {
        let tools = [ToolDefinition(name: "zsh", description: "Run command")]
        let text = "I should use the zsh tool to run that command."
        #expect(ToolCallParser.containsToolDescription(text: text, tools: tools))

        let textWithCall = "I should <tool>{\"name\":\"zsh\"}</tool> use it."
        #expect(!ToolCallParser.containsToolDescription(text: textWithCall, tools: tools))

        let unrelated = "Hello! How can I help?"
        #expect(!ToolCallParser.containsToolDescription(text: unrelated, tools: tools))
    }
}
