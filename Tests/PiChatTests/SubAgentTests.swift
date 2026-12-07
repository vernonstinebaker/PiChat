import Foundation
@testable import PiChat
import Testing

// MARK: - Test Provider

final class TextResponseProvider: Provider {
    let name: String
    let modelID: String
    let responseText: String

    init(name: String = "test", modelID: String = "test", responseText: String = "Hello from sub-agent") {
        self.name = name
        self.modelID = modelID
        self.responseText = responseText
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.textDelta(responseText))
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}

struct SubAgentTests {
    // MARK: - Concurrency Limiter

    @Test func `limiter acquire and release`() async {
        let limiter = SubAgentConcurrencyLimiter(max: 2)
        await limiter.acquire()
        await limiter.acquire()
        await limiter.release()
        await limiter.release()
        // No assertion — should not deadlock
    }

    @Test func `limiter blocks at capacity`() async {
        let limiter = SubAgentConcurrencyLimiter(max: 1)
        await limiter.acquire()
        let acquired = Locked(false)
        Task {
            await limiter.acquire()
            await acquired.withLock { $0 = true }
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        var val = await acquired.value
        #expect(!val)
        await limiter.release()
        try? await Task.sleep(nanoseconds: 50_000_000)
        val = await acquired.value
        #expect(val)
    }

    // MARK: - SubAgentTool

    @Test func `tool definition contains expected schema`() {
        let defs = [
            SubAgentDefinition(name: "reviewer", description: "Reviews code", tools: ["read"])
        ]
        let tool = SubAgentTool(
            definitions: defs,
            providerFactory: { TextResponseProvider() },
            allTools: ToolRegistry(tools: []),
            limiter: SubAgentConcurrencyLimiter(max: 3)
        )

        #expect(tool.definition.name == "delegate_to_agent")
        #expect(tool.definition.description.contains("reviewer"))
        #expect(tool.definition.description.contains("Available agents:"))
    }

    @Test func `execute with valid agent returns response`() async throws {
        let defs = [
            SubAgentDefinition(
                name: "reviewer",
                description: "Reviews code",
                systemPrompt: "You are a code reviewer",
                tools: []
            )
        ]
        let tool = SubAgentTool(
            definitions: defs,
            providerFactory: { TextResponseProvider(responseText: "Code looks good!") },
            allTools: ToolRegistry(tools: []),
            limiter: SubAgentConcurrencyLimiter(max: 3)
        )

        let call = ToolCall(
            id: "call_1",
            name: "delegate_to_agent",
            argumentsJSON: #"{"agentName":"reviewer","task":"Review this file"}"#
        )
        let result = try await tool.execute(call)
        #expect(result.contains("Code looks good!"))
    }

    @Test func `empty tools list exposes builtins not MCP`() async throws {
        let read = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads"),
            handler: { _ in "" }
        )
        let mcp = CustomTool(
            definition: ToolDefinition(name: "vk__list", description: "list"),
            handler: { _ in "" }
        )
        let list = MCPListTool(tools: [mcp])
        let context = CustomTool(
            definition: ToolDefinition(name: "context", description: "edits context"),
            handler: { _ in "" }
        )
        let provider = CapturingProvider(modelID: "mock")
        let tool = SubAgentTool(
            definitions: [SubAgentDefinition(name: "worker", description: "Does work", tools: [])],
            providerFactory: { provider },
            allTools: ToolRegistry(tools: [read, mcp, list, context]),
            limiter: SubAgentConcurrencyLimiter(max: 3)
        )
        _ = try await tool.execute(ToolCall(
            id: "c1",
            name: "delegate_to_agent",
            argumentsJSON: #"{"agentName":"worker","task":"Hello"}"#
        ))
        let names = await provider.capturedTools.map(\.name)
        #expect(names.contains("read"))
        #expect(!names.contains("vk__list"))
        #expect(!names.contains("mcp_list"))
        #expect(!names.contains("context"))
    }

    @Test func `named tools list can request context`() async throws {
        let context = CustomTool(
            definition: ToolDefinition(name: "context", description: "edits context"),
            handler: { _ in "" }
        )
        let provider = CapturingProvider(modelID: "mock")
        let tool = SubAgentTool(
            definitions: [SubAgentDefinition(name: "worker", description: "Does work", tools: ["context"])],
            providerFactory: { provider },
            allTools: ToolRegistry(tools: [context]),
            limiter: SubAgentConcurrencyLimiter(max: 3)
        )
        _ = try await tool.execute(ToolCall(
            id: "c1",
            name: "delegate_to_agent",
            argumentsJSON: #"{"agentName":"worker","task":"Hello"}"#
        ))
        let names = await provider.capturedTools.map(\.name)
        #expect(names.contains("context"))
    }

    @Test func `named tools list is exact`() async throws {
        let read = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads"),
            handler: { _ in "" }
        )
        let mcp = CustomTool(
            definition: ToolDefinition(name: "vk__list", description: "list"),
            handler: { _ in "" }
        )
        let provider = CapturingProvider(modelID: "mock")
        let tool = SubAgentTool(
            definitions: [SubAgentDefinition(name: "worker", description: "Does work", tools: ["vk__list"])],
            providerFactory: { provider },
            allTools: ToolRegistry(tools: [read, mcp]),
            limiter: SubAgentConcurrencyLimiter(max: 3)
        )
        _ = try await tool.execute(ToolCall(
            id: "c1",
            name: "delegate_to_agent",
            argumentsJSON: #"{"agentName":"worker","task":"Hello"}"#
        ))
        let names = await provider.capturedTools.map(\.name)
        #expect(names.contains("vk__list"))
        #expect(!names.contains("read"))
    }

    @Test func `child inherits parent loop veto threshold`() {
        let provider = CapturingProvider(modelID: "mock")
        let parent = AgentConfig(loopVetoThreshold: 9)
        let tool = SubAgentTool(
            definitions: [SubAgentDefinition(name: "worker", description: "Does work", tools: [])],
            providerFactory: { provider },
            allTools: ToolRegistry(tools: []),
            limiter: SubAgentConcurrencyLimiter(max: 3),
            parentConfig: parent
        )
        #expect(tool.resolvedConfig(for: "worker")?.loopVetoThreshold == 9)
    }

    @Test func `child usage is appended to the result`() async throws {
        let provider = CapturingProvider(modelID: "mock")
        let tool = SubAgentTool(
            definitions: [SubAgentDefinition(name: "worker", description: "Does work", tools: [])],
            providerFactory: { provider },
            allTools: ToolRegistry(tools: []),
            limiter: SubAgentConcurrencyLimiter(max: 3)
        )
        let result = try await tool.execute(ToolCall(
            id: "c1",
            name: "delegate_to_agent",
            argumentsJSON: #"{"agentName":"worker","task":"Hello"}"#
        ))
        #expect(result.contains("prompt=10"))
        #expect(result.contains("cached="))
    }

    @Test func `execute with invalid arguments throws`() async {
        let tool = SubAgentTool(
            definitions: [],
            providerFactory: { TextResponseProvider() },
            allTools: ToolRegistry(tools: []),
            limiter: SubAgentConcurrencyLimiter(max: 3)
        )

        let call = ToolCall(
            id: "call_1",
            name: "delegate_to_agent",
            argumentsJSON: #"{"badKey":"value"}"#
        )
        await #expect(throws: SubAgentError.invalidArguments) {
            try await tool.execute(call)
        }
    }

    @Test func `execute with unknown agent throws`() async {
        let defs = [
            SubAgentDefinition(name: "reviewer", description: "Reviews code", tools: [])
        ]
        let tool = SubAgentTool(
            definitions: defs,
            providerFactory: { TextResponseProvider() },
            allTools: ToolRegistry(tools: []),
            limiter: SubAgentConcurrencyLimiter(max: 3)
        )

        let call = ToolCall(
            id: "call_1",
            name: "delegate_to_agent",
            argumentsJSON: #"{"agentName":"nonexistent","task":"Do something"}"#
        )
        await #expect(throws: SubAgentError.self) {
            try await tool.execute(call)
        }
    }

    @Test func `execute without tools filters correctly`() async throws {
        let readTool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads"),
            handler: { _ in "file content" }
        )
        let writeTool = CustomTool(
            definition: ToolDefinition(name: "write", description: "writes"),
            handler: { _ in "written" }
        )
        let defs = [
            SubAgentDefinition(
                name: "reader",
                description: "Only reads",
                tools: ["read"]
            )
        ]
        let tool = SubAgentTool(
            definitions: defs,
            providerFactory: { TextResponseProvider(responseText: "read result") },
            allTools: ToolRegistry(tools: [readTool, writeTool]),
            limiter: SubAgentConcurrencyLimiter(max: 3)
        )

        let call = ToolCall(
            id: "call_1",
            name: "delegate_to_agent",
            argumentsJSON: #"{"agentName":"reader","task":"Read the file"}"#
        )
        let result = try await tool.execute(call)
        #expect(result.contains("read result"))
    }

    @Test func `parallel sub agents run concurrently`() async throws {
        let limiter = SubAgentConcurrencyLimiter(max: 5)
        let defs = [
            SubAgentDefinition(name: "agent-a", description: "First agent", tools: []),
            SubAgentDefinition(name: "agent-b", description: "Second agent", tools: [])
        ]
        let toolA = SubAgentTool(
            definitions: defs,
            providerFactory: { TextResponseProvider(responseText: "Agent A result") },
            allTools: ToolRegistry(tools: []),
            limiter: limiter,
            parentConfig: AgentConfig()
        )
        let toolB = SubAgentTool(
            definitions: defs,
            providerFactory: { TextResponseProvider(responseText: "Agent B result") },
            allTools: ToolRegistry(tools: []),
            limiter: limiter,
            parentConfig: AgentConfig()
        )

        async let resultA = toolA.execute(ToolCall(
            id: "call_1", name: "delegate_to_agent",
            argumentsJSON: #"{"agentName":"agent-a","task":"Task A"}"#
        ))
        async let resultB = toolB.execute(ToolCall(
            id: "call_2", name: "delegate_to_agent",
            argumentsJSON: #"{"agentName":"agent-b","task":"Task B"}"#
        ))

        let (a, b) = try await (resultA, resultB)
        #expect(a.contains("Agent A"))
        #expect(b.contains("Agent B"))
    }
}
