import Foundation

/// One-line, model-facing summary of the request context: estimated context
/// size, window, last usage, schema count, turn index, and elapsed time. It is
/// appended to the local request array only and never persisted to history.
public struct ContextMeter: Sendable, Equatable {
    public enum Detail: String, Sendable {
        case full
        case short
    }

    /// Estimated tokens the meter itself adds to every request.
    public static let reserveTokens = 64

    public var contextTokens: Int
    public var contextWindow: Int?
    public var compactionEnabled: Bool
    public var triggerFraction: Double
    public var promptTokens: Int
    public var cachedTokens: Int
    public var completionTokens: Int
    public var toolSchemaCount: Int
    public var turnIndex: Int
    public var elapsed: Duration
    public var detail: Detail

    public init(
        contextTokens: Int,
        contextWindow: Int?,
        compactionEnabled: Bool,
        triggerFraction: Double,
        promptTokens: Int,
        cachedTokens: Int,
        completionTokens: Int,
        toolSchemaCount: Int,
        turnIndex: Int,
        elapsed: Duration,
        detail: Detail
    ) {
        self.contextTokens = contextTokens
        self.contextWindow = contextWindow
        self.compactionEnabled = compactionEnabled
        self.triggerFraction = triggerFraction
        self.promptTokens = promptTokens
        self.cachedTokens = cachedTokens
        self.completionTokens = completionTokens
        self.toolSchemaCount = toolSchemaCount
        self.turnIndex = turnIndex
        self.elapsed = elapsed
        self.detail = detail
    }

    public func rendered() -> String {
        var sections: [String] = []
        var context = "[meter] "
        if detail == .full {
            context += "context "
        }
        context += "~\(Self.compactNumber(contextTokens))/\(windowText)"

        if let window = contextWindow, window > 0 {
            let percent = Self.percent(contextTokens, of: window)
            switch (detail, compactionEnabled) {
            case (.short, _):
                context += " (\(percent)%)"
            case (.full, true):
                context += " (\(percent)%, compacts at \(Self.percent(triggerFraction))%)"
            case (.full, false):
                context += " (\(percent)%, compaction off)"
            }
        } else {
            context += " (window unknown)"
        }
        sections.append(context)

        if detail == .full {
            sections.append(
                "last prompt \(Self.compactNumber(promptTokens)) "
                    + "(cached \(Self.compactNumber(cachedTokens))) "
                    + "+ completion \(Self.compactNumber(completionTokens))"
            )
            sections.append("\(toolSchemaCount) tools")
        }
        sections.append("turn \(turnIndex)")
        sections.append(Self.formatElapsed(elapsed))
        return sections.joined(separator: " · ")
    }

    public func message() -> Message {
        Message(role: .user, content: [.text(TextContent(text: rendered()))])
    }

    private var windowText: String {
        guard let contextWindow, contextWindow > 0 else { return "?" }
        return Self.compactNumber(contextWindow)
    }

    /// Integer percent of `contextTokens` against `window`, clamped 0…100.
    static func percent(_ contextTokens: Int, of window: Int) -> Int {
        let raw = Double(contextTokens) / Double(window) * 100
        return min(100, max(0, Int(raw.rounded())))
    }

    /// Fraction (0…1) rendered as a clamped integer percent.
    static func percent(_ fraction: Double) -> Int {
        min(100, max(0, Int((fraction * 100).rounded())))
    }

    /// Compact number: verbatim below 1000, one-decimal `k` below a million
    /// (trailing `.0` trimmed), one-decimal `M` above.
    static func compactNumber(_ value: Int) -> String {
        if value < 1000 {
            return String(value)
        }
        if value < 1_000_000 {
            return scaled(value, divisor: 1000, suffix: "k")
        }
        return scaled(value, divisor: 1_000_000, suffix: "M")
    }

    private static func scaled(_ value: Int, divisor: Int, suffix: String) -> String {
        let tenths = (value * 10 + divisor / 2) / divisor
        let whole = tenths / 10
        let fraction = tenths % 10
        return fraction == 0 ? "\(whole)\(suffix)" : "\(whole).\(fraction)\(suffix)"
    }

    /// Elapsed time rounded down to the second: `12s`, `1m04s`, `1h02m`.
    static func formatElapsed(_ duration: Duration) -> String {
        let seconds = max(0, Int(duration.components.seconds))
        if seconds < 60 {
            return "\(seconds)s"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes)m\(twoDigits(seconds % 60))s"
        }
        return "\(minutes / 60)h\(twoDigits(minutes % 60))m"
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}

extension Agent {
    /// Estimated tokens of a full request: every message block plus the
    /// injected system prompt, serialized tool schemas, and framing.
    func predictedRequestTokens(_ messages: [Message], toolCount: Int) -> Int {
        let messageTokens = messages.reduce(0) { $0 + $1.estimatedTokens }
        return messageTokens + requestOverheadTokens(toolCount: toolCount)
    }

    /// Request as sent to the provider: prepared history plus, when enabled,
    /// the model-facing meter as the final message. The meter never enters
    /// `messages`.
    func requestWithMeter(
        turnIndex: Int,
        elapsed: Duration,
        promptTokens: Int,
        cachedTokens: Int,
        completionTokens: Int
    ) -> ModelRequest {
        let requestMessages = prepareRequestMessages()
        let toolDefs = filteredToolDefinitions(for: requestMessages)
        let meter = ContextMeter(
            contextTokens: predictedRequestTokens(requestMessages, toolCount: toolDefs.count),
            contextWindow: effectiveContextWindow,
            compactionEnabled: config.compactionEnabled,
            triggerFraction: config.compactionTriggerFraction,
            promptTokens: promptTokens,
            cachedTokens: cachedTokens,
            completionTokens: completionTokens,
            toolSchemaCount: toolDefs.count,
            turnIndex: turnIndex,
            elapsed: elapsed,
            detail: config.meterDetail
        )
        let sentMessages = config.meterEnabled ? requestMessages + [meter.message()] : requestMessages
        return ModelRequest(
            messages: sentMessages,
            toolDefs: toolDefs,
            predictedTokens: predictedRequestTokens(sentMessages, toolCount: toolDefs.count)
        )
    }

    /// Fixed per-request overhead not present in any message: the system
    /// prompt (injected by `prepareRequestMessages` when no system message
    /// exists), tool schemas, and role/framing tokens.
    func requestOverheadTokens(toolCount: Int? = nil) -> Int {
        let systemPromptTokens = messages.contains(where: { $0.role == .system })
            ? 0
            : estimateTokens(config.systemPrompt ?? "")
        let schemas = toolCount ?? lastRequestSchemaCount
        return systemPromptTokens + schemas * estimatedSchemaOverheadTokens + 32
    }

    /// Per-request overhead as the compactor must count it. Compaction decides
    /// on `messages`, which never contain the meter, so the meter's share is
    /// reserved here instead.
    func compactionOverheadTokens() -> Int {
        requestOverheadTokens() + (config.meterEnabled ? ContextMeter.reserveTokens : 0)
    }

    /// Estimated tokens of the next request against the current history and
    /// the last request's schema count. The UI badge uses this so it agrees
    /// with the compactor instead of counting visible text alone.
    func estimatedRequestTokens() -> Int {
        let messageTokens = messages.reduce(0) { $0 + $1.estimatedTokens }
        return messageTokens + compactionOverheadTokens()
    }

    /// Nudges the estimator multiplier toward the provider's real tokenizer.
    /// EMA-weighted so one odd response cannot swing it; clamped so a bad
    /// report cannot paralyze (or unleash) compaction.
    func updateTokenCalibration(measured: Int, predicted: Int) {
        guard measured > 0, predicted > 0 else { return }
        let observed = Double(measured) / Double(predicted)
        tokenCalibration = min(3.0, max(0.5, 0.5 * tokenCalibration + 0.5 * observed))
    }
}
