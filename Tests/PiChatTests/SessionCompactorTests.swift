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

    @Test func `summary uses system role`() throws {
        let messages = makeMessages(count: 100)
        let compactor = SessionCompactor(preserveRecentCount: 6, maxMessages: 50)
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil)
        let summaryMessage = try result![#require(result?.count) - 7]
        #expect(summaryMessage.role == MessageRole.system, "Summary message should have system role")
        #expect(summaryMessage.contentText.contains("summary"), "Summary should contain 'summary'")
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
