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
