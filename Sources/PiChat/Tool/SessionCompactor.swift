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
    public let maxMessages: Int?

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
        preserveRecentCount: Int = 6,
        maxMessages: Int? = nil
    ) {
        self.contextWindow = contextWindow
        self.triggerFraction = triggerFraction
        self.fallbackThreshold = fallbackThreshold
        self.preserveRecentCount = preserveRecentCount
        self.maxMessages = maxMessages
    }

    /// If the messages exceed the token threshold or maxMessages count, compact
    /// the oldest messages (excluding the most recent `preserveRecentCount`)
    /// into a summary.
    ///
    /// - Returns: New message array with compacted prefix, or `nil` if no
    ///   compaction was needed.
    public func compactIfNeeded(_ messages: [Message]) -> [Message]? {
        let totalTokens = messages.reduce(0) { $0 + estimateTokens($1.contentText) }
        let exceedsTokenThreshold = totalTokens > tokenThreshold
        let exceedsMessageCount = maxMessages.map { messages.count > $0 } ?? false
        guard exceedsTokenThreshold || exceedsMessageCount else { return nil }
        return compact(messages)
    }

    /// Always compacts messages if there are more than `preserveRecentCount`.
    /// Preserves the system prompt and the most recent messages.
    public func compact(_ messages: [Message]) -> [Message] {
        var result: [Message] = []

        if let first = messages.first, first.role == .system {
            result.append(first)
        }

        let splitIndex = max(result.count, messages.count - preserveRecentCount)
        let toCompact = messages[result.count ..< splitIndex]
        let toPreserve = messages[splitIndex...]

        if !toCompact.isEmpty {
            let summaryText = "[Earlier conversation summary: \(toCompact.count) messages]"
            result.append(
                Message(
                    role: .system,
                    content: [.text(TextContent(text: summaryText))]
                )
            )
        }

        result.append(contentsOf: toPreserve)
        return result
    }
}
