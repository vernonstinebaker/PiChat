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

/// Split boundary that never separates an assistant tool-call message from
/// its tool-result messages: if the message at `splitIndex` is a tool result,
/// walk the boundary back so the whole exchange stays live. Never walks below
/// `prefixCount`, the protected floor (the system prefix).
func pairSafeSplitIndex(messages: [Message], splitIndex: Int, prefixCount: Int) -> Int {
    var index = min(max(splitIndex, prefixCount), messages.count)
    while index > prefixCount, index < messages.count, messages[index].role == .tool {
        index -= 1
    }
    return index
}

/// Summarizes a sequence of messages into a compact summary message.
public struct SessionCompactor: Sendable {
    public let contextWindow: Int?
    public let triggerFraction: Double
    public let fallbackThreshold: Int
    public let preserveRecentCount: Int
    public let maxMessages: Int?
    /// Output-token reserve counted against the threshold so a prompt that
    /// fits alone cannot overflow once max_tokens is included (the DGX 400).
    public let reserveTokens: Int
    /// Fixed per-request overhead (system prompt injection, serialized tool
    /// schemas, framing) counted against the threshold. Not part of any
    /// message, so the message walk alone undercounts the real request.
    public let requestOverheadTokens: Int
    /// Multiplier derived from provider-reported prompt tokens vs the
    /// estimate. Tokenizers vary per model; 1.0 trusts the heuristic.
    public let calibrationFactor: Double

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
        triggerFraction: Double = 0.85,
        fallbackThreshold: Int = 32000,
        preserveRecentCount: Int = 6,
        maxMessages: Int? = nil,
        reserveTokens: Int = 0,
        requestOverheadTokens: Int = 0,
        calibrationFactor: Double = 1.0
    ) {
        self.contextWindow = contextWindow
        self.triggerFraction = triggerFraction
        self.fallbackThreshold = fallbackThreshold
        self.preserveRecentCount = preserveRecentCount
        self.maxMessages = maxMessages
        self.reserveTokens = reserveTokens
        self.requestOverheadTokens = requestOverheadTokens
        self.calibrationFactor = calibrationFactor
    }

    private func needsCompaction(_ messages: [Message]) -> Bool {
        let messageTokens = messages.reduce(0) { $0 + $1.estimatedTokens }
        let totalTokens = Int(
            (Double(messageTokens + requestOverheadTokens) * calibrationFactor).rounded(.up)
        )
        let exceedsTokenThreshold = totalTokens + reserveTokens > tokenThreshold
        let exceedsMessageCount = maxMessages.map { messages.count > $0 } ?? false
        return exceedsTokenThreshold || exceedsMessageCount
    }

    /// If the messages exceed the token threshold (prompt estimate + reserve)
    /// or maxMessages count, compact the oldest messages (excluding the most
    /// recent `preserveRecentCount`) into a summary.
    ///
    /// - Returns: New message array with compacted prefix, or `nil` if no
    ///   compaction was needed.
    public func compactIfNeeded(_ messages: [Message]) -> [Message]? {
        guard needsCompaction(messages) else { return nil }
        return compact(messages)
    }

    /// Async variant that derives the summary from an LLM via `summarize`.
    /// When the summarizer yields nil (provider failure, empty output), the
    /// placeholder summary is used so compaction still bounds the context.
    public func compactIfNeeded(
        _ messages: [Message],
        summarize: @Sendable ([Message]) async -> String?
    ) async -> [Message]? {
        guard needsCompaction(messages) else { return nil }
        return await compactedPrefix(messages, summarize: summarize)
    }

    /// Forced compaction for user-initiated `/compress`: skips the threshold
    /// check but keeps the pair-safe boundary and LLM summarization. Returns
    /// nil when there is nothing beyond the preserved tail to summarize.
    public func compactAlways(
        _ messages: [Message],
        summarize: @Sendable ([Message]) async -> String?
    ) async -> [Message]? {
        await compactedPrefix(messages, summarize: summarize)
    }

    private func compactedPrefix(
        _ messages: [Message],
        summarize: @Sendable ([Message]) async -> String?
    ) async -> [Message]? {
        var prefixCount = 0
        if let first = messages.first, first.role == .system {
            prefixCount = 1
        }
        let splitIndex = pairSafeSplitIndex(
            messages: messages,
            splitIndex: messages.count - preserveRecentCount,
            prefixCount: prefixCount
        )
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
        let splitIndex = pairSafeSplitIndex(
            messages: messages,
            splitIndex: messages.count - preserveRecentCount,
            prefixCount: prefixCount
        )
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
        // .user role: prepareRequestMessages() injects the persona only when no
        // system message exists, so a .system summary would shadow it.
        result.append(
            Message(
                role: .user,
                content: [.text(TextContent(text: "[Earlier conversation summary]\n\(summaryText)"))]
            )
        )
        result.append(contentsOf: messages[preservedFrom...])
        return result
    }
}
