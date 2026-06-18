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

        // GLM-5.1 — reasoning_content + native tool calls (same as GLM-4/5).
        // Previously did not support reasoning_content, but the live model now emits it
        // when include_reasoning: true is sent.
        if lower.contains("glm-5.1") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                contextWindow: contextWindow
            )
        }

        // GLM-5 (non-5.1) — reasoning_content + native tool calls, same as GLM-4.
        // GLM-5.1 is checked first above and returns early, so "glm-5" won't match it.
        if lower.contains("glm-5") || lower.contains("glm5") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                contextWindow: contextWindow
            )
        }

        if lower.contains("phi-4") || lower.contains("phi4") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: false,
                contextWindow: contextWindow
            )
        }
        if lower.contains("qwen3.") || lower.contains("qwen3-") {
            // Qwen3.x is a thinking-first model family: all variants produce `reasoning_content`
            // followed by `content` when `include_reasoning: true` is sent.  Always request it
            // so the thinking bubble is populated and the system prompt hint is suppressed.
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                contextWindow: contextWindow
            )
        }
        if lower.contains("glm-4") || lower.contains("glm4") || lower.contains("z.ai/glm") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true, // answer arrives via reasoning_content (inverted)
                contextWindow: contextWindow
            )
        }
        if lower.contains("openrouter") && lower.contains("kimi") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                contextWindow: contextWindow
            )
        }
        if lower.contains("kimi") {
            // Kimi and K2.6 models route thinking via reasoning_content channel.
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                contextWindow: contextWindow
            )
        }
        // DeepSeek-flash (direct API) — reasoning_content + native tool calls.
        // The direct api.deepseek.com endpoint returns reasoning_content for flash models
        // when include_reasoning: true is sent. Proxy routes (OpenCode Go, OpenRouter, etc.)
        // may not pass include_reasoning through, so those fall through to the generic
        // flash check below.
        if lower.hasPrefix("deepseek/") && lower.contains("flash") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                contextWindow: contextWindow
            )
        }
        // DeepSeek-flash (proxy routes) — no reasoning_content, native tool calls
        if lower.contains("deepseek") && lower.contains("flash") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                contextWindow: contextWindow
            )
        }
        // Non-flash DeepSeek models (R1, V3, V3.x, V4, etc.) — reasoning + native tool calls.
        // Flash variants and local R1-Distill MLX models are handled above/below and
        // return early, so this is safe to be broad.
        // Local MLX R1-Distill models use <think> tags, not reasoning_content.
        if lower.contains("deepseek") && lower.contains("r1") && lower.contains("distill") && lower.contains("mlx") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                contextWindow: contextWindow
            )
        }
        if lower.contains("deepseek") && !lower.contains("flash") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                contextWindow: contextWindow
            )
        }
        // MiniMax via infini-ai — proxy returns thinking via ৷ tags, not reasoning_content
        // (infini-ai proxy doesn't forward include_reasoning to upstream)
        if lower.contains("infini-ai") && lower.contains("minimax") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                contextWindow: contextWindow
            )
        }
        // MiniMax via OpenCode Go / OpenRouter — proxy doesn't pass include_reasoning,
        // so reasoning_content is not returned. Direct routes do return reasoning_content.
        if (lower.contains("opencode go") || lower.contains("openrouter")) && lower.contains("minimax") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                contextWindow: contextWindow
            )
        }
        // MiniMax provider route on the local proxy rejects include_reasoning.
        if lower.hasPrefix("nvidia/minimaxai/") || lower.hasPrefix("minimaxai/") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                contextWindow: contextWindow
            )
        }
        // MiniMax (direct/Pro) — reasoning_content + native tool calls
        if lower.contains("minimax") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                contextWindow: contextWindow
            )
        }
        // Grok (x.ai) — reasoning_content + native tool calls when accessed directly.
        // OpenRouter does not pass include_reasoning, so Grok via OpenRouter has no reasoning_content.
        if lower.contains("openrouter") && lower.contains("grok") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                contextWindow: contextWindow
            )
        }
        // Grok (direct/x.ai) — reasoning_content + native tool calls
        if lower.contains("grok") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                contextWindow: contextWindow
            )
        }
        // Claude / Sonnet (Anthropic via OpenRouter) — no reasoning_content, native tool calls
        if lower.contains("claude") || lower.contains("sonnet") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                contextWindow: contextWindow
            )
        }
        // MiMo (OpenCode Go) — reasoning_content + native tool calls
        if lower.contains("mimo") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                contextWindow: contextWindow
            )
        }
        // Nemotron (Nvidia) — reasoning model, but OpenRouter does not pass
        // include_reasoning so reasoning_content is not returned via that route.
        // Local MLX Nemotron models emit reasoning via .thinking blocks.
        if lower.contains("openrouter"), lower.contains("nemotron") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                contextWindow: contextWindow
            )
        }
        if lower.contains("nemotron") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                contextWindow: contextWindow
            )
        }
        // Local Gemma-4 MLX routes currently stream plain content, not `reasoning_content`.
        if
            lower.contains("gemma-4"),
            lower.hasPrefix("mlx-community/")
            || lower.hasPrefix("lmstudio-community/")
            || lower.hasPrefix("prism-ml/")
        {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                contextWindow: contextWindow
            )
        }
        // Gemma-4 remote/proxy thinking models — reasoning_content + native tool calls
        if lower.contains("gemma-4") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                contextWindow: contextWindow
            )
        }
        // Gemma-2, Gemma-3, Gemma-3n — no reasoning_content, XML tool calls
        if lower.contains("gemma") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                contextWindow: contextWindow
            )
        }
        return ModelFormatConfig(
            supportsReasoningContent: false,
            requiresReasoningContent: false,
            contextWindow: contextWindow
        )
    }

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
