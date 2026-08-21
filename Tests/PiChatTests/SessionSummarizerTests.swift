import Foundation
@testable import PiChat
import Testing

// MARK: - Scripted summarization provider

/// Emits a scripted event sequence per call and records the messages it
/// was asked to summarize.
final class ScriptedSummaryProvider: Provider, @unchecked Sendable {
    let name = "summary-test"
    let modelID = "summary-model"

    private let lock = NSLock()
    private var calls: [[Message]] = []
    private var scripts: [[StreamEvent]]

    init(scripts: [[StreamEvent]]) {
        self.scripts = scripts
    }

    var receivedMessages: [[Message]] {
        lock.withLock { calls }
    }

    /// Queues scripts ahead of any remaining ones (history-building calls).
    func prepend(scripts: [[StreamEvent]]) {
        lock.withLock {
            self.scripts.insert(contentsOf: scripts, at: 0)
        }
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        lock.withLock {
            calls.append(messages)
        }
        let script = lock.withLock {
            scripts.isEmpty ? [] : scripts.removeFirst()
        }
        return AsyncThrowingStream { continuation in
            continuation.yield(.start)
            for event in script {
                continuation.yield(event)
            }
            if
                script.contains(where: {
                    if case .error = $0 {
                        true
                    } else {
                        false
                    }
                })
            {
                continuation.finish()
            } else {
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
        }
    }
}

// MARK: - SessionSummarizer

struct SessionSummarizerTests {
    private func makeMessages() -> [Message] {
        [
            Message(role: .user, content: [.text(TextContent(text: "Fix the login bug in Auth.swift"))]),
            Message(role: .assistant, content: [.text(TextContent(text: "I'll start by reading Auth.swift."))]),
            Message(role: .user, content: [.text(TextContent(text: "Also check the tests"))])
        ]
    }

    @Test func `summarizes via provider stream`() async {
        let provider = ScriptedSummaryProvider(scripts: [
            [.textDelta("The user asked to fix a login bug "), .textDelta("in Auth.swift.")]
        ])
        let summarizer = SessionSummarizer(provider: provider)

        let summary = await summarizer.summarize(makeMessages())

        #expect(summary == "The user asked to fix a login bug in Auth.swift.")
    }

    @Test func `returns nil when provider throws`() async {
        let provider = ScriptedSummaryProvider(scripts: [[]])
        let summarizer = SessionSummarizer(provider: provider)

        // A stream that throws immediately: simulate with an erroring provider.
        let erroringProvider = ErroringSummaryProvider()
        let erroring = SessionSummarizer(provider: erroringProvider)
        let nilSummary = await erroring.summarize(makeMessages())
        #expect(nilSummary == nil)

        // Empty script (no text deltas) also yields nil.
        let emptySummary = await summarizer.summarize(makeMessages())
        #expect(emptySummary == nil)
    }

    @Test func `returns nil on in-band error event`() async {
        let provider = ScriptedSummaryProvider(scripts: [
            [.textDelta("partial"), .error(ProviderError.apiError("boom"))]
        ])
        let summarizer = SessionSummarizer(provider: provider)

        let summary = await summarizer.summarize(makeMessages())

        #expect(summary == nil)
    }

    @Test func `ignores thinking deltas`() async {
        let provider = ScriptedSummaryProvider(scripts: [
            [.thinkingDelta("internal reasoning"), .textDelta("clean summary")]
        ])
        let summarizer = SessionSummarizer(provider: provider)

        let summary = await summarizer.summarize(makeMessages())

        #expect(summary == "clean summary")
    }

    @Test func `prompt contains transcript with roles`() async throws {
        let provider = ScriptedSummaryProvider(scripts: [
            [.textDelta("summary")]
        ])
        let summarizer = SessionSummarizer(provider: provider)

        _ = await summarizer.summarize(makeMessages())

        let requestMessages = provider.receivedMessages.first
        let requestText = requestMessages?.map(\.contentText).joined(separator: "\n") ?? ""
        #expect(requestText.contains("Fix the login bug in Auth.swift"))
        #expect(requestText.contains("Also check the tests"))
        let prompt = try #require(requestMessages).map(\.contentText).joined(separator: "\n")
        #expect(prompt.lowercased().contains("user:"))
        #expect(prompt.lowercased().contains("assistant:"))
    }

    @Test func `empty input returns nil without calling provider`() async {
        let provider = ScriptedSummaryProvider(scripts: [
            [.textDelta("should not be called")]
        ])
        let summarizer = SessionSummarizer(provider: provider)

        let summary = await summarizer.summarize([])

        #expect(summary == nil)
        #expect(provider.receivedMessages.isEmpty)
    }
}

/// Provider whose stream throws immediately.
final class ErroringSummaryProvider: Provider, @unchecked Sendable {
    let name = "erroring"
    let modelID = "erroring-model"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: ProviderError.networkError(
                URLError(.networkConnectionLost)
            ))
        }
    }
}

// MARK: - SessionCompactor async summarizing path

struct SessionCompactorSummarizeTests {
    private func overflowingMessages() -> [Message] {
        (0 ..< 12).map { i in
            Message(role: i % 2 == 0 ? .user : .assistant, content: [
                .text(TextContent(text: String(repeating: "x", count: 500)))
            ])
        }
    }

    @Test func `injects real summary when summarize succeeds`() async throws {
        let compactor = SessionCompactor(
            contextWindow: nil,
            triggerFraction: 0.8,
            fallbackThreshold: 1000,
            preserveRecentCount: 4
        )

        let compacted = await compactor.compactIfNeeded(overflowingMessages()) { _ in
            "Real LLM summary of the earlier conversation."
        }

        let result = try #require(compacted)
        #expect(result.count == 5) // system-less input: summary + 4 preserved
        let summaryMessage = try #require(result.first)
        #expect(summaryMessage.role == .user)
        #expect(summaryMessage
            .contentText == "[Earlier conversation summary]\nReal LLM summary of the earlier conversation.")
        #expect(result.dropFirst().count == 4)
    }

    @Test func `falls back to placeholder when summarize returns nil`() async throws {
        let compactor = SessionCompactor(
            contextWindow: nil,
            triggerFraction: 0.8,
            fallbackThreshold: 1000,
            preserveRecentCount: 4
        )

        let compacted = await compactor.compactIfNeeded(overflowingMessages()) { _ in nil }

        let result = try #require(compacted)
        let summaryMessage = try #require(result.first)
        #expect(summaryMessage.contentText.contains("[Earlier conversation summary: 8 messages]"))
    }

    @Test func `returns nil when threshold not exceeded`() async {
        let compactor = SessionCompactor(
            contextWindow: nil,
            triggerFraction: 0.8,
            fallbackThreshold: 100_000,
            preserveRecentCount: 4
        )
        let messages = overflowingMessages()

        let compacted = await compactor.compactIfNeeded(messages) { _ in
            Issue.record("Summarizer should not be called below threshold")
            return nil
        }

        #expect(compacted == nil)
    }

    @Test func `preserves leading system message`() async throws {
        var messages = [Message(role: .system, content: [.text(TextContent(text: "You are PiChat."))])]
        messages.append(contentsOf: overflowingMessages())
        let compactor = SessionCompactor(
            contextWindow: nil,
            triggerFraction: 0.8,
            fallbackThreshold: 1000,
            preserveRecentCount: 4
        )

        let compacted = await compactor.compactIfNeeded(messages) { _ in "summary" }

        let result = try #require(compacted)
        #expect(result.first?.contentText == "You are PiChat.")
        #expect(result.count == 6) // system + summary + 4 preserved
    }
}

// MARK: - Agent-level compaction wiring

struct AgentCompactionIntegrationTests {
    /// Builds enough history (via real runs) that the next run exceeds the
    /// compaction threshold with messages older than `preserveRecentCount`.
    private func buildHistory(
        _ agent: Agent,
        provider: ScriptedSummaryProvider,
        answerText: String,
        turns: Int
    ) async throws {
        provider.prepend(scripts: (0 ..< turns).map { _ in [.textDelta(answerText)] })
        for _ in 0 ..< turns {
            for try await _ in agent.run(input: String(repeating: "q", count: 200)) {}
        }
    }

    @Test func `agent compaction uses provider summarization`() async throws {
        let provider = ScriptedSummaryProvider(scripts: [
            [.textDelta("LLM summary of history")],
            [.textDelta("final answer")]
        ])
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        await agent.applyConfig(AgentConfig(compactionEnabled: true, compactionTokenThreshold: 100_000))

        try await buildHistory(agent, provider: provider, answerText: String(repeating: "a", count: 100), turns: 4)
        let historyCount = await agent.messages.count

        await agent.applyConfig(AgentConfig(compactionEnabled: true, compactionTokenThreshold: 100))
        for try await _ in agent.run(input: String(repeating: "q", count: 200)) {}

        let final = await agent.messages
        #expect(final.contains { $0.contentText.contains("LLM summary of history") })
        #expect(final.contains { $0.contentText.contains("final answer") })
        #expect(final.count < historyCount + 2)
    }

    @Test func `agent compaction falls back to placeholder when summary fails`() async throws {
        let provider = ScriptedSummaryProvider(scripts: [
            [.error(ProviderError.apiError("summary backend down"))],
            [.textDelta("final answer")]
        ])
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        await agent.applyConfig(AgentConfig(compactionEnabled: true, compactionTokenThreshold: 100_000))

        try await buildHistory(agent, provider: provider, answerText: String(repeating: "a", count: 100), turns: 4)

        await agent.applyConfig(AgentConfig(compactionEnabled: true, compactionTokenThreshold: 100))
        for try await _ in agent.run(input: String(repeating: "q", count: 200)) {}

        let final = await agent.messages
        #expect(final.contains { $0.contentText.contains("[Earlier conversation summary:") })
        #expect(final.contains { $0.contentText.contains("final answer") })
    }
}
