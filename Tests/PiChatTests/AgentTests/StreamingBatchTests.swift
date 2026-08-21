import Foundation
@testable import PiChat
import Testing

// MARK: - Streaming Batch Provider

/// Emits a sequence of `.textDelta` events rapidly, then `.done`.
final class RapidTokenProvider: Provider {
    let name: String
    let modelID: String
    let tokenCount: Int
    let token: String

    init(name: String, modelID: String, tokenCount: Int, token: String = "a") {
        self.name = name
        self.modelID = modelID
        self.tokenCount = tokenCount
        self.token = token
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            for _ in 0 ..< tokenCount {
                continuation.yield(.textDelta(token))
            }
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}

// MARK: - Tests

@Suite("Agent streaming batching")
struct AgentStreamingBatchTests {
    @Test func `batched streaming reduces message updates`() async throws {
        let provider = RapidTokenProvider(name: "rapid", modelID: "r", tokenCount: 100)
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(
                maxToolIterations: 1,
                streamingBatchInterval: .milliseconds(100)
            )
        )
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Hello") {
            events.append(event)
        }

        let updateCount = events.count { event in
            if case .messageUpdate = event {
                return true
            }
            return false
        }
        let assistantEndMessages = events.compactMap { event -> Message? in
            if case let .messageEnd(msg) = event, msg.role == .assistant {
                return msg
            }
            return nil
        }

        #expect(updateCount <= 2, "Expected at most 2 updates with 100ms interval, got \(updateCount)")
        #expect(assistantEndMessages.count == 1, "Expected exactly 1 assistant messageEnd")
    }

    @Test func `batched streaming accumulates full text`() async throws {
        let provider = RapidTokenProvider(name: "rapid", modelID: "r", tokenCount: 50, token: "x")
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(
                maxToolIterations: 1,
                streamingBatchInterval: .milliseconds(100)
            )
        )
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Hello") {
            events.append(event)
        }

        let assistantEndMessage = events.compactMap { event -> Message? in
            if case let .messageEnd(msg) = event, msg.role == .assistant {
                return msg
            }
            return nil
        }.first

        let finalText = assistantEndMessage?.contentText ?? ""
        #expect(finalText == String(repeating: "x", count: 50), "Final text should contain all 50 tokens")
    }

    @Test func `zero batch interval emits every update`() async throws {
        let provider = RapidTokenProvider(name: "rapid", modelID: "r", tokenCount: 10)
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(
                maxToolIterations: 1,
                streamingBatchInterval: .zero
            )
        )
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Hello") {
            events.append(event)
        }

        let updateCount = events.count { event in
            if case .messageUpdate = event {
                return true
            }
            return false
        }

        #expect(updateCount >= 9, "Expected at least 9 updates with zero interval, got \(updateCount)")
    }
}
