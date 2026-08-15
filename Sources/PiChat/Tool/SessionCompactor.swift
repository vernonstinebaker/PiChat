import Foundation

/// Deterministic over-estimating token budget heuristic (~10-15% high so
/// caps fail safe). The char arm covers dense code and CJK; the word arm
/// covers prose with many short words.
public func estimateTokens(_ text: String) -> Int {
    if text.isEmpty {
        return 0
    }
    let chars = text.utf8.count
    let words = text.split(whereSeparator: \.isWhitespace).count
    let charTokens = Int((Double(chars) / 3.6).rounded(.up))
    let wordTokens = Int((Double(words) * 1.4).rounded(.up))
    return max(charTokens, wordTokens)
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

    /// Async variant that derives the summary from an LLM via `summarize`.
    /// When the summarizer yields nil (provider failure, empty output), the
    /// placeholder summary is used so compaction still bounds the context.
    public func compactIfNeeded(
        _ messages: [Message],
        summarize: @Sendable ([Message]) async -> String?
    ) async -> [Message]? {
        let totalTokens = messages.reduce(0) { $0 + estimateTokens($1.contentText) }
        let exceedsTokenThreshold = totalTokens > tokenThreshold
        let exceedsMessageCount = maxMessages.map { messages.count > $0 } ?? false
        guard exceedsTokenThreshold || exceedsMessageCount else { return nil }

        var prefixCount = 0
        if let first = messages.first, first.role == .system {
            prefixCount = 1
        }
        let splitIndex = max(prefixCount, messages.count - preserveRecentCount)
        let toCompact = Array(messages[prefixCount ..< splitIndex])
        guard !toCompact.isEmpty else { return nil }

        let summaryText = await summarize(toCompact)
            ?? "[Earlier conversation summary: \(toCompact.count) messages]"
        return assemble(
            messages: messages,
            prefixCount: prefixCount,
            summaryText: summaryText,
            preservedFrom: splitIndex
        )
    }

    /// Always compacts messages if there are more than `preserveRecentCount`.
    /// Preserves the system prompt and the most recent messages.
    public func compact(_ messages: [Message]) -> [Message] {
        var prefixCount = 0
        if let first = messages.first, first.role == .system {
            prefixCount = 1
        }
        let splitIndex = max(prefixCount, messages.count - preserveRecentCount)
        let toCompactCount = splitIndex - prefixCount
        let summaryText = "[Earlier conversation summary: \(toCompactCount) messages]"
        return assemble(
            messages: messages,
            prefixCount: prefixCount,
            summaryText: summaryText,
            preservedFrom: splitIndex
        )
    }

    private func assemble(
        messages: [Message],
        prefixCount: Int,
        summaryText: String,
        preservedFrom: Int
    ) -> [Message] {
        var result = Array(messages.prefix(prefixCount))
        result.append(
            Message(
                role: .system,
                content: [.text(TextContent(text: summaryText))]
            )
        )
        result.append(contentsOf: messages[preservedFrom...])
        return result
    }
}
