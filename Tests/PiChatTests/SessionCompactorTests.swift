import Foundation
@testable import PiChat
import Testing

@Suite("SessionCompactor")
struct SessionCompactorTests {
    private func makeMessages(count: Int, role: MessageRole = .user) -> [Message] {
        (0 ..< count).map { i in
            Message(role: role, content: [.text(TextContent(text: "Message \(i)"))])
        }
    }

    @Test func `compacts messages when exceeding max messages`() throws {
        let messages = makeMessages(count: 100)
        let compactor = SessionCompactor(preserveRecentCount: 6, maxMessages: 50)
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil, "Should compact when over maxMessages")
        let count = try #require(result?.count)
        #expect(count <= 52, "Expected <= 52 messages (system + summary + 6 recent)")
    }

    @Test func `skips compaction when under max messages`() {
        let messages = makeMessages(count: 40)
        let compactor = SessionCompactor(preserveRecentCount: 6, maxMessages: 50)
        let result = compactor.compactIfNeeded(messages)
        #expect(result == nil, "Should not compact when under maxMessages")
    }

    @Test func `preserves system message`() {
        var messages = [Message(role: .system, content: [.text(TextContent(text: "System prompt"))])]
        messages.append(contentsOf: makeMessages(count: 100))
        let compactor = SessionCompactor(preserveRecentCount: 6, maxMessages: 50)
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil)
        #expect(result?.first?.role == .system, "First message should be system prompt")
    }

    @Test func `preserves recent messages`() throws {
        let messages = makeMessages(count: 100)
        let compactor = SessionCompactor(preserveRecentCount: 6, maxMessages: 50)
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil)
        let lastMessage = try #require(result?.last)
        #expect(lastMessage.contentText == "Message 99", "Last message should be the most recent")
    }

    @Test func `summary uses user role with marker`() throws {
        // Phase 28: .user role — a .system summary would shadow the persona prompt
        // injected by prepareRequestMessages().
        let messages = makeMessages(count: 100)
        let compactor = SessionCompactor(preserveRecentCount: 6, maxMessages: 50)
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil)
        let summaryMessage = try result![#require(result?.count) - 7]
        #expect(summaryMessage.role == MessageRole.user, "Summary message must use user role")
        #expect(summaryMessage.contentText.contains("[Earlier conversation summary]"))
    }

    @Test func `compacts by token threshold when max messages nil`() {
        // 1000 tokens of text (4000 chars)
        let text = String(repeating: "x", count: 4000)
        let messages = [Message(role: .user, content: [.text(TextContent(text: text))])]
        let compactor = SessionCompactor(
            contextWindow: nil,
            fallbackThreshold: 500,
            preserveRecentCount: 6
        )
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil, "Should compact when token threshold exceeded")
    }

    @Test func `respects both token and count thresholds`() throws {
        let messages = makeMessages(count: 100)
        let compactor = SessionCompactor(
            contextWindow: nil,
            fallbackThreshold: 10,
            preserveRecentCount: 6,
            maxMessages: 50
        )
        // Both thresholds exceeded (100 > 50 messages, and tokens > 10)
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil)
        #expect(try #require(result?.count) <= 52)
    }
}

// MARK: - Token estimator (over-counting by design)

struct TokenEstimatorTests {
    @Test func `empty string is zero`() {
        #expect(estimateTokens("") == 0)
    }

    @Test func `dense no-space text uses char arm`() {
        let dense = String(repeating: "x", count: 3600)
        #expect(estimateTokens(dense) >= 1000)
    }

    @Test func `prose of short words uses word arm`() {
        let prose = Array(repeating: "a ", count: 100).joined()
        #expect(estimateTokens(prose) >= 140)
    }

    @Test func `estimates never below legacy chars-over-four heuristic`() {
        let samples = [
            String(repeating: "x", count: 1000),
            Array(repeating: "word ", count: 200).joined(),
            String(repeating: "\u{4e2d}\u{6587}", count: 500),
            "func test() { return 42 }"
        ]
        for sample in samples {
            let legacy = sample.utf8.count / 4
            #expect(
                estimateTokens(sample) >= legacy,
                "under-counting regression for sample of \(sample.utf8.count) bytes"
            )
        }
    }
}

// MARK: - Phase 41: shared pair-safe boundary

struct PairSafeBoundaryTests {
    private let messages: [Message] = [
        Message(role: .system, content: [.text(TextContent(text: "System"))]),
        Message(role: .user, content: [.text(TextContent(text: "old request"))]),
        Message(role: .assistant, content: [
            .toolCall(ToolCallBlock(id: "c0", name: "read", arguments: [:]))
        ]),
        Message(role: .tool, content: [.text(TextContent(text: "r0a"))], toolCallID: "c0", toolName: "read"),
        Message(role: .tool, content: [.text(TextContent(text: "r0b"))], toolCallID: "c0", toolName: "read"),
        Message(role: .assistant, content: [.text(TextContent(text: "done"))])
    ]

    @Test func `boundary inside a result run pulls the call along`() {
        #expect(pairSafeSplitIndex(messages: messages, splitIndex: 4, prefixCount: 1) == 2)
    }

    @Test func `boundary outside a result run is unchanged`() {
        #expect(pairSafeSplitIndex(messages: messages, splitIndex: 5, prefixCount: 1) == 5)
    }

    @Test func `boundary never walks below the protected floor`() {
        #expect(pairSafeSplitIndex(messages: messages, splitIndex: 4, prefixCount: 3) == 3)
    }

    @Test func `boundary at the end of the array is bounds safe`() {
        #expect(pairSafeSplitIndex(messages: messages, splitIndex: messages.count, prefixCount: 1) == messages.count)
    }
}

struct SessionCompactorPhase28Tests {
    private func bulky(_ n: Int) -> [Message] {
        (0 ..< n).map { i in
            Message(role: i % 2 == 0 ? .user : .assistant, content: [
                .text(TextContent(text: String(repeating: "x", count: 400)))
            ])
        }
    }

    @Test func `reserve counts toward trigger`() {
        // 10 messages x ~167 tokens (400 chars / 3.6 rounded up) ≈ 1670 tokens.
        // Window 2000 at 0.85 → threshold 1700. Without reserve 1670 < 1700: no
        // compaction. With an 8192 reserve it must compact.
        let messages = bulky(10)
        let noReserve = SessionCompactor(contextWindow: 2000, triggerFraction: 0.85, preserveRecentCount: 4)
        #expect(noReserve.compactIfNeeded(messages) == nil, "Under threshold without reserve")

        let withReserve = SessionCompactor(
            contextWindow: 2000, triggerFraction: 0.85, preserveRecentCount: 4, reserveTokens: 8192
        )
        #expect(withReserve.compactIfNeeded(messages) != nil, "Reserve must push over threshold")
    }

    @Test func `boundary never splits call from results`() throws {
        var messages = bulky(10)
        // Simulate a mid-run exchange tail: assistant tool_call + 2 tool results.
        messages.append(Message(id: UUID(), role: .assistant, content: [
            .toolCall(ToolCallBlock(id: "c1", name: "read", arguments: [:]))
        ]))
        messages.append(Message(
            role: .tool,
            content: [.text(TextContent(text: "r1"))],
            toolCallID: "c1",
            toolName: "read"
        ))
        messages.append(Message(
            role: .tool,
            content: [.text(TextContent(text: "r2"))],
            toolCallID: "c1",
            toolName: "read"
        ))

        let compactor = SessionCompactor(
            contextWindow: 1000, triggerFraction: 0.85, preserveRecentCount: 3, reserveTokens: 0
        )
        let compacted = compactor.compactIfNeeded(messages)
        let result = try #require(compacted)
        // The preserved tail must contain the assistant tool_call together with
        // both results (preserveRecentCount 3 = exactly the exchange).
        let tail = result.suffix(3)
        #expect(tail.first?.role == .assistant)
        #expect(tail.first?.content.contains {
            if case .toolCall = $0 {
                true
            } else {
                false
            }
        } == true)
        #expect(result.filter { $0.role == .tool }.count == 2)
    }

    @Test func `boundary inside result run pulls the call along`() throws {
        var messages = bulky(10)
        messages.append(Message(id: UUID(), role: .assistant, content: [
            .toolCall(ToolCallBlock(id: "c1", name: "read", arguments: [:]))
        ]))
        messages.append(Message(
            role: .tool,
            content: [.text(TextContent(text: "r1"))],
            toolCallID: "c1",
            toolName: "read"
        ))
        messages.append(Message(
            role: .tool,
            content: [.text(TextContent(text: "r2"))],
            toolCallID: "c1",
            toolName: "read"
        ))

        // preserveRecentCount 2 would split between r1 and r2 — the boundary must
        // move back to keep the whole exchange.
        let compactor = SessionCompactor(
            contextWindow: 1000, triggerFraction: 0.85, preserveRecentCount: 2, reserveTokens: 0
        )
        let compacted = compactor.compactIfNeeded(messages)
        let result = try #require(compacted)
        let tail = result.suffix(3)
        #expect(tail.first?.role == .assistant, "Call must be pulled into the preserved tail")
        #expect(result.filter { $0.role == .tool }.count == 2)
    }

    @Test func `clean boundary unchanged`() throws {
        let messages = bulky(10)
        let compactor = SessionCompactor(
            contextWindow: 1000, triggerFraction: 0.85, preserveRecentCount: 4, reserveTokens: 0
        )
        let result = try #require(compactor.compactIfNeeded(messages))
        #expect(result.filter { $0.role == .tool }.isEmpty)
        #expect(result.count == 5) // summary + 4 preserved
    }

    @Test func `compactAlways ignores threshold`() async throws {
        let messages = bulky(3)
        let compactor = SessionCompactor(
            contextWindow: 1_000_000, triggerFraction: 0.85, preserveRecentCount: 2
        )
        let result = try #require(await compactor.compactAlways(messages, summarize: { _ in "Forced summary." }))
        #expect(result.count == 3) // summary + 2 preserved
        #expect(result.first?.role == .user)
        #expect(result.first?.contentText.contains("Forced summary.") == true)
    }

    @Test func `compactAlways returns nil when nothing to compact`() async {
        let messages = bulky(1)
        let compactor = SessionCompactor(preserveRecentCount: 6)
        let result = await compactor.compactAlways(messages, summarize: { _ in "unused" })
        #expect(result == nil)
    }
}
