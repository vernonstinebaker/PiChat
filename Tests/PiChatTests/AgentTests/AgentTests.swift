import Foundation
@testable import PIChat
import Testing

struct AgentTests {
    @Test func agentInitializesWithDefaults() async {
        let provider = MockProvider(name: "mock", api: "mock", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let config = await agent.config
        #expect(config.maxToolIterations == 50)
    }

    @Test func agentRunAppendsUserMessage() async throws {
        let provider = MockProvider(name: "mock", api: "mock", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Hello") {
            events.append(event)
        }
        #expect(!events.isEmpty)
    }

    @Test func agentRunEmitsAgentStartAndEnd() async throws {
        let provider = MockProvider(name: "mock", api: "mock", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Hello") {
            events.append(event)
        }
        let startCount = events.count(where: { event in
            if case .agentStart = event { return true }
            return false
        })
        let endCount = events.count(where: { event in
            if case .agentEnd = event { return true }
            return false
        })
        #expect(startCount == 1)
        #expect(endCount == 1)
    }

    @Test func agentRunStreamsAssistantResponse() async throws {
        let provider = MockProvider(name: "mock", api: "mock", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Hello") {
            events.append(event)
        }
        let messageEnds = events.filter { event in
            if case .messageEnd = event { return true }
            return false
        }
        #expect(!messageEnds.isEmpty)
    }

    @Test func agentRunCancellation() async throws {
        let provider = MockProvider(name: "mock", api: "mock", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let abort = AbortSignal()

        let task = Task {
            var events: [AgentEvent] = []
            for try await event in agent.run(input: "Hello", abort: abort) {
                events.append(event)
            }
            return events
        }

        try? await Task.sleep(nanoseconds: 10_000_000)
        abort.abort()
        let events = try await task.value
        #expect(!events.isEmpty)
    }

    @Test func agentRunWithMessages() async throws {
        let provider = MockProvider(name: "mock", api: "mock", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let messages = [Message(role: .user, content: [.text(TextContent(text: "Hi"))])]
        var events: [AgentEvent] = []
        for try await event in agent.run(messages: messages) {
            events.append(event)
        }
        #expect(!events.isEmpty)
    }

    @Test func agentRunPropagatesProviderError() async throws {
        let provider = ErrorMockProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        var events: [AgentEvent] = []
        do {
            for try await event in agent.run(input: "Hi") {
                events.append(event)
            }
        } catch {
            #expect(events.contains(where: { event in
                if case .agentStart = event { return true }
                return false
            }))
        }
    }

    @Test func agentIncludesSystemPromptAndReasoningOption() async throws {
        let provider = CapturingProvider(modelID: "lmstudio-community/GLM-4.7-Flash-MLX-6bit")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(
            provider: provider,
            tools: registry,
            config: AgentConfig(systemPrompt: "Project context here")
        )

        for try await _ in agent.run(input: "Hello") {}

        #expect(provider.capturedMessages.first?.role == .system)
        #expect(provider.capturedMessages.first?.contentText == "Project context here")
        #expect(provider.capturedMessages.last?.role == .user)
        #expect(provider.capturedOptions?.thinkingEnabled == true)
    }

    @Test func agentPreservesStructuredReasoningBlocks() async throws {
        let provider = InvertedStructuredAgentProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)

        var finalAssistant: Message?
        for try await event in agent.run(input: "Hello") {
            if case let .messageEnd(message) = event, message.role == .assistant {
                finalAssistant = message
            }
        }

        let thinking = finalAssistant?.content.compactMap { block -> String? in
            if case let .thinking(content) = block { return content.thinking }
            return nil
        }.joined(separator: "")
        let response = finalAssistant?.content.compactMap { block -> String? in
            if case let .text(content) = block { return content.text }
            return nil
        }.joined(separator: "")

        #expect(thinking == "I'll check the Programming folder and count the projects.")
        #expect(response ==
            "The user wants to know how many projects exist. I should inspect the folder contents first.")
    }

    @Test func agentEmitsUsageUpdates() async throws {
        let provider = CapturingProvider(modelID: "mock")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)

        var usageReceived: ChatUsage?
        for try await event in agent.run(input: "Hello") {
            if case let .usageUpdate(usage) = event {
                usageReceived = usage
            }
        }

        #expect(usageReceived != nil)
        #expect(usageReceived?.totalTokens == 30)
    }

    @Test func agentRejectsConcurrentRuns() async throws {
        // Given an agent with a provider that sleeps (or we can just run it twice)
        // Since we need to trigger it concurrently, we'll use a provider that suspends slightly
        let provider = SleepyProvider()
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))

        // When we run it twice concurrently
        async let run1 = {
            var events: [AgentEvent] = []
            for try await event in agent.run(input: "First") {
                events.append(event)
            }
            return events
        }()

        try await Task.sleep(nanoseconds: 10_000_000) // Small yield to let run1 start

        async let run2 = {
            var events: [AgentEvent] = []
            for try await event in agent.run(input: "Second") {
                events.append(event)
            }
            return events
        }()

        let events1 = try await run1
        let events2 = try await run2

        // run1 should complete successfully
        #expect(events1.contains(where: {
            if case .agentStart = $0 { return true }
            return false
        }))

        // run2 should fail with Agent is already running
        #expect(events2.contains(where: {
            if case let .error(err) = $0, err == "Agent is already running" { return true }
            return false
        }))
    }

    @Test func agentExecutesToolsInParallel() async throws {
        let provider = MultipleToolsProvider()
        let sleepyTool1 = CustomTool(
            definition: ToolDefinition(name: "sleep1", description: "sleeps"),
            handler: { _ in
                try await Task.sleep(nanoseconds: 100_000_000)
                return "done1"
            }
        )
        let sleepyTool2 = CustomTool(
            definition: ToolDefinition(name: "sleep2", description: "sleeps"),
            handler: { _ in
                try await Task.sleep(nanoseconds: 100_000_000)
                return "done2"
            }
        )
        let registry = ToolRegistry(tools: [sleepyTool1, sleepyTool2])
        let agent = Agent(provider: provider, tools: registry, config: AgentConfig(maxToolIterations: 1))

        let start = Date()
        for try await _ in agent.run(input: "Do multiple things") {}
        let duration = Date().timeIntervalSince(start)

        // Both tools take 0.1s. Sequential would be > 0.2s. Parallel should be ~0.1s.
        // We give some margin for test execution overhead (e.g. < 0.18s)
        #expect(duration < 0.18)
    }
}

// MARK: - Error Mock Provider

final class ErrorMockProvider: Provider {
    let name = "error"
    let api = "error"
    let modelID = "error"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: ProviderError.apiError("Mock error"))
        }
    }
}

final class CapturingProvider: Provider, @unchecked Sendable {
    let name = "capturing"
    let api = "test"
    let modelID: String
    var capturedMessages: [Message] = []
    var capturedOptions: StreamOptions?

    init(modelID: String) {
        self.modelID = modelID
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        capturedMessages = messages
        capturedOptions = options
        return AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.usage(ChatUsage(promptTokens: 10, completionTokens: 20, totalTokens: 30)))
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}

final class InvertedStructuredAgentProvider: Provider {
    let name = "inverted-agent"
    let api = "test"
    let modelID = "glm-inverted"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.thinkingDelta("I'll check the Programming folder and count the projects."))
            continuation
                .yield(
                    .textDelta(
                        "The user wants to know how many projects exist. I should inspect the folder contents first."
                    )
                )
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}

final class SleepyProvider: Provider {
    let name = "sleepy"
    let api = "test"
    let modelID = "sleepy"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                continuation.yield(.start)
                try? await Task.sleep(nanoseconds: 100_000_000) // 0.1s sleep
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
        }
    }
}

final class MultipleToolsProvider: Provider {
    let name = "multi"
    let api = "test"
    let modelID = "multi"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.toolCallStart(index: 0, id: "call_1", name: "sleep1"))
            continuation.yield(.toolCallDelta(index: 0, delta: "{}"))
            continuation.yield(.toolCallEnd(index: 0))
            continuation.yield(.toolCallStart(index: 1, id: "call_2", name: "sleep2"))
            continuation.yield(.toolCallDelta(index: 1, delta: "{}"))
            continuation.yield(.toolCallEnd(index: 1))
            continuation.yield(.done(finishReason: .toolCalls))
            continuation.finish()
        }
    }
}
