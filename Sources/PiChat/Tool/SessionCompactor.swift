import Foundation

/// Basic token estimator: ~4 characters per token (rough heuristic).
public func estimateTokens(_ text: String) -> Int {
    text.utf8.count / 4
}

/// Summarizes a sequence of messages into a compact summary message.
public struct SessionCompactor: Sendable {
    public let contextWindow: Int?
    public let triggerFraction: Double
    public let fallbackThreshold: Int
    public let preserveRecentCount: Int

    /// Resolved token threshold used for the compaction decision.
    /// When `contextWindow` is set, this is `triggerFraction * contextWindow`.
    /// Otherwise, this is `fallbackThreshold`.
    public var tokenThreshold: Int {
        if let contextWindow {
            return Int(Double(contextWindow) * triggerFraction)
        }
        return fallbackThreshold
    }

    public init(
        contextWindow: Int? = nil,
        triggerFraction: Double = 0.8,
        fallbackThreshold: Int = 32000,
        preserveRecentCount: Int = 6
    ) {
        self.contextWindow = contextWindow
        self.triggerFraction = triggerFraction
        self.fallbackThreshold = fallbackThreshold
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
