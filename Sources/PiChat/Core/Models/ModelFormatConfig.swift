import Foundation

public struct ModelFormatConfig: Sendable {
    public let supportsReasoningContent: Bool
    /// When true, `include_reasoning: true` must always be sent regardless of the user toggle.
    /// Without it, GLM-4 outputs its entire thinking chain as the `content` response and never
    /// emits a clean answer token — the model describes what it will say inside the chain but
    /// never says it. `include_reasoning: true` causes GLM to emit the clean answer separately
    /// via `reasoning_content`, which `invertChannels` then routes to the response bubble.
    public let requiresReasoningContent: Bool
    public let toolCallStrategy: ToolCallParsingStrategy

    public static func detect(for modelID: String) -> ModelFormatConfig {
        let lower = modelID.lowercased()

        if lower.contains("glm-5.1") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }

        // GLM-5 (non-5.1) — reasoning_content + native tool calls, same as GLM-4.
        // GLM-5.1 is checked first above and returns early, so "glm-5" won't match it.
        if lower.contains("glm-5") || lower.contains("glm5") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }

        if lower.contains("phi-4") || lower.contains("phi4") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: false,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        if lower.contains("qwen3.") || lower.contains("qwen3-") {
            // Qwen3.x is a thinking-first model family: all variants produce `reasoning_content`
            // followed by `content` when `include_reasoning: true` is sent.  Always request it
            // so the thinking bubble is populated and the system prompt hint is suppressed.
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        if lower.contains("glm-4") || lower.contains("glm4") || lower.contains("z.ai/glm") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true, // answer arrives via reasoning_content (inverted)
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        if lower.contains("kimi") {
            // Kimi and K2.6 models route thinking via reasoning_content channel.
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        // DeepSeek-V4-Flash — no reasoning_content, but uses native tool calls
        // Must be checked BEFORE the main DeepSeek block which excludes flash.
        if lower.contains("deepseek") && lower.contains("flash") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        // Non-flash DeepSeek models (R1, V3, V3.x, V4, etc.) — reasoning + native tool calls.
        // Flash variants are handled above and return early, so this is safe to be broad.
        if lower.contains("deepseek") && !lower.contains("flash") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        // MiniMax (m2.5, m2.7, etc.) — reasoning_content + native tool calls
        if lower.contains("minimax") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        // Grok (x.ai) — reasoning_content + native tool calls
        if lower.contains("grok") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        // Claude / Sonnet (Anthropic via OpenRouter) — no reasoning_content, native tool calls
        if lower.contains("claude") || lower.contains("sonnet") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        // Ling (SiliconFlow/InclusionAI) — reasoning_content + native tool calls
        if lower.contains("ling") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        // MiMo (OpenCode Go) — reasoning_content + native tool calls
        if lower.contains("mimo") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        if lower.contains("gemma") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false,
                toolCallStrategy: XMLToolCallStrategy()
            )
        }
        return ModelFormatConfig(
            supportsReasoningContent: false,
            requiresReasoningContent: false,
            toolCallStrategy: XMLToolCallStrategy()
        )
    }
}
