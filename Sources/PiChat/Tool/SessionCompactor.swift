import Foundation

/// Basic token estimator: ~4 characters per token (rough heuristic).
public func estimateTokens(_ text: String) -> Int {
    text.utf8.count / 4
}

/// Summarizes a sequence of messages into a compact summary message.
public struct SessionCompactor: Sendable {
    public let tokenThreshold: Int
    public let preserveRecentCount: Int

    public init(tokenThreshold: Int = 32_000, preserveRecentCount: Int = 6) {
        self.tokenThreshold = tokenThreshold
        self.preserveRecentCount = preserveRecentCount
    }

    /// If the messages exceed the token threshold, compact the oldest messages
    /// (excluding the most recent `preserveRecentCount`) into a summary.
    ///
    /// - Returns: New message array with compacted prefix, or `nil` if no
    ///   compaction was needed.
    public func compactIfNeeded(_ messages: [Message]) -> [Message]? {
        let totalTokens = messages.reduce(0) { $0 + estimateTokens($1.contentText) }
        guard totalTokens > tokenThreshold else { return nil }

        let splitIndex = max(0, messages.count - preserveRecentCount)
        let toCompact = Array(messages.prefix(splitIndex))
        let toPreserve = Array(messages.suffix(preserveRecentCount))

        let summaryText = "[Earlier conversation summary: "
            + "\(toCompact.count) messages covering "
            + toCompact.compactMap { msg -> String? in
                switch msg.role {
                case .user: "user query"
                case .assistant: "assistant response"
                case .tool: "tool result (\(msg.toolName ?? "unknown"))"
                case .system: nil
                }
            }.joined(separator: ", ")
            + "]"

        let summaryMessage = Message(
            role: .user,
            content: [.text(TextContent(text: summaryText))]
        )

        return [summaryMessage] + toPreserve
    }
}
