import Foundation
@testable import PiChat
import Testing

// MARK: - Probes

/// Provider whose requests and usage reports are scriptable. Records every
/// request it receives so tests can assert on actual wire size.
final class ContextProbeProvider: Provider, @unchecked Sendable {
    let name = "context-probe"
    let modelID = "context-probe"
    private let state = ContextProbeState()

    var capturedRequests: [[Message]] {
        get async { await state.requests }
    }

    /// promptTokens reported back for each non-summary request.
    var reportedPromptTokens: [Int] = []
    /// Error to emit on the first non-summary request (context-length shape).
    var firstRequestError: Error?
    /// Error to emit on every non-summary request.
    var everyRequestError: Error?

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                if messages.first?.contentText == SessionSummarizer.summarySystemPrompt {
                    continuation.yield(.start)
                    continuation.yield(.textDelta("probe summary"))
                    continuation.yield(.done(finishReason: .stop))
                    continuation.finish()
                    return
                }
                let turn = await state.record(messages: messages)
                continuation.yield(.start)
                if let everyRequestError {
                    continuation.yield(.error(everyRequestError))
                    continuation.finish()
                    return
                }
                if turn == 1, let firstRequestError {
                    continuation.yield(.error(firstRequestError))
                    continuation.finish()
                    return
                }
                if turn == 1 {
                    continuation.yield(.toolCallStart(id: "call_1", name: "probe"))
                    continuation.yield(.toolCallDelta(delta: "{}"))
                    continuation.yield(.toolCallEnd)
                } else {
                    continuation.yield(.textDelta("final answer"))
                }
                if turn <= reportedPromptTokens.count {
                    continuation.yield(.usage(ChatUsage(
                        promptTokens: reportedPromptTokens[turn - 1],
                        completionTokens: 8,
                        totalTokens: reportedPromptTokens[turn - 1] + 8
                    )))
                }
                continuation.yield(.done(finishReason: turn == 1 ? .toolCalls : .stop))
                continuation.finish()
            }
        }
    }
}

actor ContextProbeState {
    private(set) var requests: [[Message]] = []

    func record(messages: [Message]) -> Int {
        requests.append(messages)
        return requests.count
    }
}

struct ContextLengthTestError: LocalizedError {
    let message: String
    var errorDescription: String? {
        message
    }
}

// MARK: - Estimate basis

@Suite("Context accounting")
struct ContextAccountingTests {
    // MARK: Message.estimatedTokens

    @Test func `estimated tokens includes tool call arguments`() {
        let body = String(repeating: "a", count: 10000)
        let call = ToolCallBlock(id: "call_1", name: "write", arguments: [
            "filePath": .string("hello.txt"),
            "contents": .string(body)
        ])
        let message = Message(role: .assistant, content: [.toolCall(call)])
        #expect(message.estimatedTokens > 2500, "write arguments carry the file body")
        #expect(message.contentText.isEmpty, "visible text alone would miss the body entirely")
    }

    @Test func `estimated tokens includes images`() {
        let message = Message(role: .user, content: [
            .image(ImageContent(data: "base64", mimeType: "image/png"))
        ])
        #expect(message.estimatedTokens >= 1100)
    }

    // MARK: Compactor overhead + calibration

    @Test func `compactor counts request overhead`() {
        let messages = (0 ..< 10).map { i in
            Message(role: .user, content: [.text(TextContent(text: "Message \(i)"))])
        }
        let compactor = SessionCompactor(
            fallbackThreshold: 10000,
            preserveRecentCount: 6,
            requestOverheadTokens: 20000
        )
        #expect(compactor.compactIfNeeded(messages) != nil, "overhead alone must trip the trigger")
    }

    @Test func `compactor applies calibration factor`() {
        // ~2,250 estimated tokens of text: under 3,000, but 2× calibration pushes past it.
        let text = String(repeating: "word ", count: 160)
        let messages = (0 ..< 10).map { i in
            Message(role: .user, content: [.text(TextContent(text: "\(i) \(text)"))])
        }
        let uncalibrated = SessionCompactor(
            fallbackThreshold: 3000,
            preserveRecentCount: 6
        )
        #expect(uncalibrated.compactIfNeeded(messages) == nil)
        let calibrated = SessionCompactor(
            fallbackThreshold: 3000,
            preserveRecentCount: 6,
            calibrationFactor: 2.0
        )
        #expect(calibrated.compactIfNeeded(messages) != nil, "2× calibration must halve the headroom")
    }

    // MARK: Agent calibration from provider usage

    @Test func `agent calibrates from provider usage`() async throws {
        let provider = ContextProbeProvider()
        provider.reportedPromptTokens = [40000, 40000]
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        let events = try await collectEvents(agent.run(input: "hello"))
        #expect(events.contains { $0.isFinalAnswer })
        let calibration = await agent.tokenCalibration
        #expect(calibration > 1.5, "provider reporting ~2× the estimate must raise calibration")
    }

    // MARK: Pre-flight clamp

    @Test func `clamp elides pre tail tool call arguments`() {
        let body = String(repeating: "b", count: 20000)
        var messages: [Message] = [Message(role: .system, content: [.text(TextContent(text: "system"))])]
        messages.append(Message(role: .user, content: [.text(TextContent(text: "write it"))]))
        messages.append(Message(role: .assistant, content: [
            .toolCall(ToolCallBlock(id: "call_1", name: "write", arguments: ["contents": .string(body)]))
        ]))
        messages.append(Message(
            role: .tool,
            content: [.text(TextContent(text: "wrote it"))],
            toolCallID: "call_1",
            toolName: "write"
        ))
        for i in 0 ..< 6 {
            messages.append(Message(role: .user, content: [.text(TextContent(text: "note \(i)"))]))
            messages.append(Message(role: .assistant, content: [.text(TextContent(text: "ack \(i)"))]))
        }

        let clamped = ContextClamp.clamped(messages, toBudget: 600)
        #expect(clamped.count == messages.count)
        #expect(clamped[0].contentText == "system", "system prompt is never elided")
        guard case let .toolCall(call)? = clamped[2].content.first else {
            Issue.record("tool-call block must survive clamping")
            return
        }
        #expect(call.id == "call_1")
        #expect(call.name == "write")
        let elidedEstimate = ContextClamp.totalEstimated(clamped)
        #expect(elidedEstimate <= 600, "clamped context must fit the budget")
    }

    @Test func `clamp truncates oversized tail tool result`() {
        let huge = String(repeating: "c", count: 40000)
        let messages = [
            Message(role: .system, content: [.text(TextContent(text: "system"))]),
            Message(role: .user, content: [.text(TextContent(text: "run it"))]),
            Message(role: .assistant, content: [
                .toolCall(ToolCallBlock(id: "call_1", name: "shell", arguments: ["command": .string("cat")]))
            ]),
            Message(role: .tool, content: [.text(TextContent(text: huge))], toolCallID: "call_1", toolName: "shell")
        ]
        let clamped = ContextClamp.clamped(messages, toBudget: 800)
        let toolText = clamped[3].contentText
        #expect(toolText.utf8.count < huge.utf8.count, "tail tool result must be truncated")
        #expect(toolText.contains("truncated"), "truncation must be marked")
    }

    @Test func `clamp leaves small context unchanged`() {
        let messages = [
            Message(role: .system, content: [.text(TextContent(text: "system"))]),
            Message(role: .user, content: [.text(TextContent(text: "hi"))]),
            Message(role: .assistant, content: [.text(TextContent(text: "hello"))])
        ]
        #expect(ContextClamp.clamped(messages, toBudget: 10000) == messages)
    }

    @Test func `clamp bounds request size before send`() async throws {
        let provider = ContextProbeProvider()
        let bigResult = String(repeating: "result ", count: 20000) // ~25k estimated tokens
        let probeTool = CustomTool(
            definition: ToolDefinition(name: "probe", description: "returns filler"),
            handler: { _ in bigResult }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [probeTool]),
            config: AgentConfig(
                maxToolIterations: 4,
                maxTokens: 256,
                compactionEnabled: false,
                contextWindow: 2000
            )
        )
        let events = try await collectEvents(agent.run(input: "run the probe"))
        #expect(events.contains { $0.isFinalAnswer })
        let requests = await provider.capturedRequests
        #expect(requests.count >= 2)
        let lastSize = try #require(requests.last?.reduce(0) { $0 + $1.estimatedTokens })
        #expect(lastSize <= 2000, "post-tool-turn request must be clamped to the window")
    }

    // MARK: Window learning + recovery

    @Test func `parses DGX style context limit`() {
        let dgx = "maximum context length is 65536 tokens. However, you requested 8192 output tokens "
            + "and provided a prompt containing at least 57345 input tokens, for a total of at least 65537 tokens"
        #expect(parseContextLengthLimit(dgx) == 65536)
        let openAI = "This model's maximum context length is 4096 tokens. However, you requested "
            + "12587 tokens. Please reduce the length of the messages or completion."
        #expect(parseContextLengthLimit(openAI) == 4096)
        let localKVCache = "[Local Server] API error: prompt has 26853 tokens but the configured "
            + "local KV cache limit is 24576; compact the conversation or raise the local cache limit"
        #expect(parseContextLengthLimit(localKVCache) == 24576)
        #expect(parseContextLengthLimit("kv cache limit exhausted") == nil)
        #expect(parseContextLengthLimit("prompt has 26853 tokens") == nil)
        #expect(parseContextLengthLimit("invalid request: model not found") == nil)
        #expect(parseContextLengthLimit("bad gateway") == nil)
    }

    @Test func `learns window and retries once`() async throws {
        let provider = ContextProbeProvider()
        provider.firstRequestError = ContextLengthTestError(
            message: "maximum context length is 65536 tokens. However, you requested 8192 output tokens"
        )
        let filler = String(repeating: "filler ", count: 400)
        var seed: [Message] = []
        for i in 0 ..< 12 {
            seed.append(Message(role: .user, content: [.text(TextContent(text: "\(i) \(filler)"))]))
            seed.append(Message(role: .assistant, content: [.text(TextContent(text: "Reply \(i) \(filler)"))]))
        }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(maxToolIterations: 4, maxTokens: 8192, contextWindow: 131_072),
            initialMessages: seed
        )
        let events = try await collectEvents(agent.run(input: "hello"))
        #expect(events.contains { $0.isFinalAnswer }, "run must recover and finish")
        #expect(events.contains { event in
            guard case let .contextWindowLearned(limit) = event else { return false }
            return limit == 65536
        })
        let requests = await provider.capturedRequests
        #expect(requests.count >= 2, "the failed request must be retried")
        let learned = await agent.learnedContextWindow
        #expect(learned == 65536)
    }

    @Test func `non context errors still fail the run`() async throws {
        let provider = ContextProbeProvider()
        provider.everyRequestError = ContextLengthTestError(message: "rate limit exceeded")
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        let events = try await collectEvents(agent.run(input: "hello"))
        #expect(events.contains { event in
            guard case let .error(text) = event else { return false }
            return text.contains("rate limit exceeded")
        }, "error must surface to the UI")
        #expect(events.contains { event in
            guard case let .runEnd(outcome) = event else { return false }
            return outcome.kind == .error
        })
        let learned = await agent.learnedContextWindow
        #expect(learned == nil)
    }

    @Test func `second context error does not retry forever`() async throws {
        let provider = ContextProbeProvider()
        provider.everyRequestError = ContextLengthTestError(
            message: "maximum context length is 65536 tokens. However, you requested 8192 output tokens"
        )
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        let events = try await collectEvents(agent.run(input: "hello"))
        let requests = await provider.capturedRequests
        #expect(requests.count == 2, "exactly one retry, then the run fails")
        let learnedEvents = events.filter { event in
            guard case .contextWindowLearned = event else { return false }
            return true
        }
        #expect(learnedEvents.count == 1, "the window is learned once, not repeatedly")
        #expect(events.contains { event in
            guard case let .runEnd(outcome) = event else { return false }
            return outcome.kind == .error
        }, "a second context error must fail the run")
    }

    // MARK: Session persistence

    @MainActor @Test func `session snapshot carries learned window`() {
        let session = AgentSession()
        session.learnedContextWindow = 65536
        let data = session.snapshot()
        #expect(data.learnedContextWindow == 65536)
        let restored = AgentSession()
        restored.restore(from: data)
        #expect(restored.learnedContextWindow == 65536)
    }
}

// MARK: - Test helpers

private extension ContextAccountingTests {
    func collectEvents(_ stream: AsyncThrowingStream<AgentEvent, Error>) async throws -> [AgentEvent] {
        var events: [AgentEvent] = []
        for try await event in stream {
            events.append(event)
        }
        return events
    }
}

private extension AgentEvent {
    var isFinalAnswer: Bool {
        guard case let .messageEnd(message) = self else { return false }
        return message.role == .assistant && message.contentText.contains("final answer")
    }
}
