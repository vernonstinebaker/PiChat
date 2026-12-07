import Foundation
@testable import PiChat
import Testing

struct RunOutcomeTests {
    @Test func `clean stop emits completed run end`() async throws {
        let provider = CapturingProvider(modelID: "mock")
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        var outcome: RunOutcome?
        for try await event in agent.run(input: "Hello") {
            if case let .runEnd(value) = event {
                outcome = value
            }
        }
        #expect(outcome?.kind == .completed)
    }

    @Test func `max iterations emits run end`() async throws {
        let provider = MultiTurnToolProvider(maxTurns: 100)
        let tool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads files")
        ) { _ in "content" }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [tool]),
            config: AgentConfig(maxToolIterations: 3)
        )
        var outcome: RunOutcome?
        for try await event in agent.run(input: "Keep going") {
            if case let .runEnd(value) = event {
                outcome = value
            }
        }
        #expect(outcome?.kind == .maxIterations)
    }

    @Test func `loop breaker emits observations and run end`() async throws {
        let provider = DuplicateToolLoopProvider()
        let tool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads files")
        ) { _ in "ok" }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [tool]),
            config: AgentConfig(maxToolIterations: 10)
        )
        var observations: [ToolLoopObservation] = []
        var outcome: RunOutcome?
        for try await event in agent.run(input: "Read Package.swift") {
            switch event {
            case let .loopObservation(observation):
                observations.append(observation)
            case let .runEnd(value):
                outcome = value
            default:
                break
            }
        }
        #expect(observations.contains { $0.level == .warn })
        #expect(observations.contains { $0.level == .veto })
        #expect(observations.contains { $0.level == .breaker })
        #expect(outcome?.kind == .loopBreaker)
    }

    @Test func `schema count on run end is max not sum`() async throws {
        let provider = TwoUsageProvider()
        let read = CustomTool(
            definition: ToolDefinition(name: "read", description: "Read"),
            handler: { _ in "" }
        )
        let grep = CustomTool(
            definition: ToolDefinition(name: "grep", description: "Grep"),
            handler: { _ in "" }
        )
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: [read, grep]))
        var outcome: RunOutcome?
        for try await event in agent.run(input: "Hello") {
            if case let .runEnd(value) = event {
                outcome = value
            }
        }
        // read + grep + the context verb are the advertised builtins.
        #expect(outcome?.toolSchemaCount == 3)
        #expect(outcome?.promptTokens == 250)
        #expect(outcome?.cachedTokens == 170)
    }
}

final class TwoUsageProvider: Provider, @unchecked Sendable {
    let name = "two-usage"
    let modelID = "mock"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.usage(ChatUsage(
                promptTokens: 100,
                completionTokens: 10,
                totalTokens: 110,
                cachedTokens: 80,
                toolSchemaCount: 6
            )))
            continuation.yield(.usage(ChatUsage(
                promptTokens: 150,
                completionTokens: 10,
                totalTokens: 160,
                cachedTokens: 90,
                toolSchemaCount: 8
            )))
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}
