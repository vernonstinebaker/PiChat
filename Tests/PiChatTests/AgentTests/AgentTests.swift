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
