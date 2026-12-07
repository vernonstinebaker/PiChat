import Foundation
@testable import PiChat
import Testing

/// Provider that emits a tool call on turn 1 and a final answer afterwards,
/// recording the estimated prompt size of every request it receives.
final class CompactionProbeProvider: Provider, @unchecked Sendable {
    let name = "compaction-probe"
    let modelID = "compaction-probe"
    private let state = CompactionProbeState()

    var capturedPromptSizes: [Int] {
        get async { await state.sizes }
    }

    var capturedRequests: [[Message]] {
        get async { await state.requests }
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                // SessionSummarizer reuses the provider for its summary call;
                // answer it without touching the conversation turn counter.
                if messages.first?.contentText == SessionSummarizer.summarySystemPrompt {
                    continuation.yield(.start)
                    continuation.yield(.textDelta("probe summary"))
                    continuation.yield(.done(finishReason: .stop))
                    continuation.finish()
                    return
                }
                let turn = await state.record(messages: messages)
                continuation.yield(.start)
                if turn == 1 {
                    continuation.yield(.toolCallStart(id: "call_1", name: "probe"))
                    continuation.yield(.toolCallDelta(delta: "{}"))
                    continuation.yield(.toolCallEnd)
                    continuation.yield(.done(finishReason: .toolCalls))
                } else {
                    continuation.yield(.textDelta("final answer"))
                    continuation.yield(.done(finishReason: .stop))
                }
                continuation.finish()
            }
        }
    }
}

actor CompactionProbeState {
    private(set) var sizes: [Int] = []
    private(set) var requests: [[Message]] = []

    func record(messages: [Message]) -> Int {
        requests.append(messages)
        sizes.append(messages.reduce(0) { $0 + estimateTokens($1.contentText) })
        return requests.count
    }
}

struct PerTurnCompactionTests {
    @Test func `config defaults compaction trigger fraction to 85 percent`() {
        #expect(AgentConfig().compactionTriggerFraction == 0.85)
    }

    @Test func `mid-run tool result triggers compaction before next turn`() async throws {
        // Seed sits just under the trigger (0.85 × 6000 − 512 reserve ≈ 4588),
        // so turn 1 goes out uncompacted. The tool result pushes the context
        // over the threshold; the per-turn check must compact before turn 2.
        // Meter off: its reserve is covered by ContextMeterTests.
        let provider = CompactionProbeProvider()
        let bigText = String(repeating: "word ", count: 160) // ~224 estimated tokens
        var seed: [Message] = []
        for i in 0 ..< 10 {
            seed.append(Message(role: .user, content: [.text(TextContent(text: "\(i) \(bigText)"))]))
            seed.append(Message(role: .assistant, content: [.text(TextContent(text: "Reply \(i) \(bigText)"))]))
        }
        let probeTool = CustomTool(
            definition: ToolDefinition(name: "probe", description: "returns filler"),
            handler: { _ in String(repeating: "result ", count: 250) }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [probeTool]),
            config: AgentConfig(
                maxToolIterations: 3,
                maxTokens: 512,
                compactionEnabled: true,
                contextWindow: 6000,
                meterEnabled: false
            ),
            initialMessages: seed
        )

        for try await _ in agent.run(input: "Start work") {}

        let sizes = await provider.capturedPromptSizes
        try #require(sizes.count == 2, "expected exactly two provider requests")
        #expect(sizes[1] < sizes[0], "turn-2 request must be smaller after mid-run compaction")
        let finalMessages = await agent.messages
        let summaryCount = finalMessages.count(where: { $0.contentText.hasPrefix("[Earlier conversation summary]") })
        #expect(summaryCount == 1, "exactly one summary message expected")
    }

    @Test func `persona survives compaction`() async throws {
        let provider = CompactionProbeProvider()
        let bigText = String(repeating: "word ", count: 160)
        var seed: [Message] = []
        for i in 0 ..< 6 {
            seed.append(Message(role: .user, content: [.text(TextContent(text: "\(i) \(bigText)"))]))
            seed.append(Message(role: .assistant, content: [.text(TextContent(text: "Reply \(i) \(bigText)"))]))
        }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(
                systemPrompt: "PERSONA-MARKER you are PiChat",
                compactionEnabled: true,
                contextWindow: 2000
            ),
            initialMessages: seed
        )

        for try await _ in agent.run(input: "Hello") {}

        let requests = await provider.capturedRequests
        try #require(!requests.isEmpty)
        let firstRequest = requests[0]
        #expect(firstRequest.first?.role == .system)
        #expect(firstRequest.first?.contentText.contains("PERSONA-MARKER") == true)
        let summary = firstRequest.dropFirst().first
        #expect(summary?.role == .user)
        #expect(summary?.contentText.hasPrefix("[Earlier conversation summary]") == true)
    }

    @Test func `compactNow forces compaction even when auto compaction disabled`() async {
        let provider = CompactionProbeProvider()
        let bigText = String(repeating: "word ", count: 160)
        var seed: [Message] = []
        for i in 0 ..< 6 {
            seed.append(Message(role: .user, content: [.text(TextContent(text: "\(i) \(bigText)"))]))
            seed.append(Message(role: .assistant, content: [.text(TextContent(text: "Reply \(i) \(bigText)"))]))
        }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(compactionEnabled: false),
            initialMessages: seed
        )

        let didCompact = await agent.compactNow()
        #expect(didCompact)
        let finalMessages = await agent.messages
        #expect(finalMessages.count < seed.count)
        #expect(finalMessages.contains { $0.contentText.hasPrefix("[Earlier conversation summary]") })
    }

    @Test func `compactNow returns false for short history`() async {
        let provider = CompactionProbeProvider()
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(compactionEnabled: false),
            initialMessages: [Message(role: .user, content: [.text(TextContent(text: "Hi"))])]
        )

        let didCompact = await agent.compactNow()
        #expect(!didCompact)
        let finalMessages = await agent.messages
        #expect(finalMessages.count == 1)
    }
}
