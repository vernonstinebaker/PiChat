import Foundation

public struct ModelFormatConfig: Sendable {
    public let supportsReasoningContent: Bool
    /// When true, `include_reasoning: true` must always be sent regardless of the user toggle.
    /// Without it, GLM-4 outputs its entire thinking chain as the `content` response and never
    /// emits a clean answer token — the model describes what it will say inside the chain but
    /// never says it. `include_reasoning: true` causes GLM to emit the clean answer separately
    /// via `reasoning_content`, which `invertChannels` then routes to the response bubble.
    public let requiresReasoningContent: Bool
    /// Model's context window in tokens. `nil` when the model is not recognized.
    public let contextWindow: Int?

    public static func detect(for modelID: String) -> ModelFormatConfig {
        let lower = modelID.lowercased()
        let contextWindow = detectContextWindow(for: lower)
        let rule = formatRules.first { $0.match(lower) }
        return ModelFormatConfig(
            supportsReasoningContent: rule?.supports ?? false,
            requiresReasoningContent: rule?.requires ?? false,
            contextWindow: contextWindow
        )
    }

    private struct FormatRule: Sendable {
        let match: @Sendable (String) -> Bool
        let supports: Bool
        let requires: Bool
    }

    /// Order is significant — first match wins. Keep GLM-5.1 before GLM-5,
    /// OpenRouter+kimi before generic kimi, etc.
    private static let formatRules: [FormatRule] = [
        FormatRule(match: { $0.contains("glm-5.1") }, supports: true, requires: true),
        FormatRule(match: { $0.contains("glm-5") || $0.contains("glm5") }, supports: true, requires: true),
        FormatRule(match: { $0.contains("phi-4") || $0.contains("phi4") }, supports: true, requires: false),
        FormatRule(match: { $0.contains("qwen3.") || $0.contains("qwen3-") }, supports: true, requires: true),
        FormatRule(
            match: { $0.contains("glm-4") || $0.contains("glm4") || $0.contains("z.ai/glm") },
            supports: true, requires: true
        ),
        FormatRule(match: { $0.contains("openrouter") && $0.contains("kimi") }, supports: false, requires: false),
        FormatRule(match: { $0.contains("kimi") }, supports: true, requires: true),
        FormatRule(match: { $0.hasPrefix("deepseek/") && $0.contains("flash") }, supports: true, requires: true),
        FormatRule(match: { $0.contains("deepseek") && $0.contains("flash") }, supports: false, requires: false),
        FormatRule(match: {
            $0.contains("deepseek") && $0.contains("r1") && $0.contains("distill") && $0.contains("mlx")
        }, supports: false, requires: false),
        FormatRule(match: { $0.contains("deepseek") && !$0.contains("flash") }, supports: true, requires: true),
        FormatRule(match: { $0.contains("infini-ai") && $0.contains("minimax") }, supports: false, requires: false),
        FormatRule(match: {
            ($0.contains("opencode go") || $0.contains("openrouter")) && $0.contains("minimax")
        }, supports: false, requires: false),
        FormatRule(
            match: { $0.hasPrefix("nvidia/minimaxai/") || $0.hasPrefix("minimaxai/") },
            supports: false,
            requires: false
        ),
        FormatRule(match: { $0.contains("minimax") }, supports: true, requires: true),
        FormatRule(match: { $0.contains("openrouter") && $0.contains("grok") }, supports: false, requires: false),
        FormatRule(match: { $0.contains("grok") }, supports: true, requires: true),
        FormatRule(match: { $0.contains("claude") || $0.contains("sonnet") }, supports: false, requires: false),
        FormatRule(match: { $0.contains("mimo") }, supports: true, requires: true),
        FormatRule(match: { $0.contains("openrouter") && $0.contains("nemotron") }, supports: false, requires: false),
        FormatRule(match: { $0.contains("nemotron") }, supports: true, requires: true),
        FormatRule(match: {
            $0.contains("gemma-4")
                && ($0.hasPrefix("mlx-community/") || $0.hasPrefix("lmstudio-community/") || $0.hasPrefix("prism-ml/"))
        }, supports: false, requires: false),
        FormatRule(match: { $0.contains("gemma-4") }, supports: true, requires: true),
        FormatRule(match: { $0.contains("gemma") }, supports: false, requires: false)
    ]

    /// Detect context window size from a model ID.
    /// Scans for patterns like "32k", "200k", "8k" (number followed by k) and returns the value in tokens.
    /// Falls back to 32K for known model families, nil for unrecognized models.
    private static func detectContextWindow(for lowerModelID: String) -> Int? {
        // Scan for "Nk" pattern (e.g., "32k", "200k", "8k") in the model ID
        var index = lowerModelID.startIndex
        while index < lowerModelID.endIndex {
            let char = lowerModelID[index]
            if char.isNumber {
                // Collect consecutive digits
                var digitsEnd = index
                while digitsEnd < lowerModelID.endIndex, lowerModelID[digitsEnd].isNumber {
                    digitsEnd = lowerModelID.index(after: digitsEnd)
                }
                let numberStr = String(lowerModelID[index ..< digitsEnd])
                if digitsEnd < lowerModelID.endIndex, lowerModelID[digitsEnd] == "k" {
                    if let value = Int(numberStr) {
                        // Convention: smaller windows (< 100k) use powers of 2,
                        // larger windows (>= 100k) use multiples of 1000.
                        let multiplier = value >= 100 ? 1000 : 1024
                        return value * multiplier
                    }
                }
                index = digitsEnd
            } else {
                index = lowerModelID.index(after: index)
            }
        }

        // Known model families — return 32K default when no explicit window is encoded
        let knownFamilies = [
            "llama", "gpt", "claude", "sonnet", "glm", "phi", "qwen",
            "deepseek", "minimax", "kimi", "mimo", "nemotron",
            "gemma", "grok", "mistral", "mixtral", "command"
        ]
        for family in knownFamilies where lowerModelID.contains(family) {
            return 32768
        }

        return nil
    }
}
