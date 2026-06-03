import Foundation

public struct ModelFormatConfig: Sendable {
    public let supportsReasoningContent: Bool
    /// When true, `include_reasoning: true` must always be sent regardless of the user toggle.
    /// Without it, GLM-4 outputs its entire thinking chain as the `content` response and never
    /// emits a clean answer token — the model describes what it will say inside the chain but
    /// never says it. `include_reasoning: true` causes GLM to emit the clean answer separately
    /// via `reasoning_content`, which `invertChannels` then routes to the response bubble.
    public let requiresReasoningContent: Bool

    public static func detect(for modelID: String) -> ModelFormatConfig {
        let lower = modelID.lowercased()

        // GLM-5.1 — reasoning_content + native tool calls (same as GLM-4/5).
        // Previously did not support reasoning_content, but the live model now emits it
        // when include_reasoning: true is sent.
        if lower.contains("glm-5.1") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true
            )
        }

        // GLM-5 (non-5.1) — reasoning_content + native tool calls, same as GLM-4.
        // GLM-5.1 is checked first above and returns early, so "glm-5" won't match it.
        if lower.contains("glm-5") || lower.contains("glm5") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true
            )
        }

        if lower.contains("phi-4") || lower.contains("phi4") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: false
            )
        }
        if lower.contains("qwen3.") || lower.contains("qwen3-") {
            // Qwen3.x is a thinking-first model family: all variants produce `reasoning_content`
            // followed by `content` when `include_reasoning: true` is sent.  Always request it
            // so the thinking bubble is populated and the system prompt hint is suppressed.
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true
            )
        }
        if lower.contains("glm-4") || lower.contains("glm4") || lower.contains("z.ai/glm") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true // answer arrives via reasoning_content (inverted)
            )
        }
        if lower.contains("kimi") {
            // Kimi and K2.6 models route thinking via reasoning_content channel.
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true
            )
        }
        // DeepSeek-V4-Flash via SiliconFlow — reasoning_content + native tool calls
        // The flash variant now supports reasoning_content when served via the proxy.
        // Must be checked BEFORE the main DeepSeek block.
        if lower.contains("deepseek") && lower.contains("flash") && lower.contains("siliconflow") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: false
            )
        }
        // DeepSeek-flash (other routes) — no reasoning_content, but uses native tool calls
        if lower.contains("deepseek") && lower.contains("flash") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false
            )
        }
        // Non-flash DeepSeek models (R1, V3, V3.x, V4, etc.) — reasoning + native tool calls.
        // Flash variants and local R1-Distill MLX models are handled above/below and
        // return early, so this is safe to be broad.
        // Local MLX R1-Distill models use <think> tags, not reasoning_content.
        if lower.contains("deepseek") && lower.contains("r1") && lower.contains("distill") && lower.contains("mlx") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false
            )
        }
        if lower.contains("deepseek") && !lower.contains("flash") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true
            )
        }
        // MiniMax via infini-ai — proxy returns thinking via ৷ tags, not reasoning_content
        // (infini-ai proxy doesn't forward include_reasoning to upstream)
        if lower.contains("infini-ai") && lower.contains("minimax") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false
            )
        }
        // MiniMax via OpenCode Go / OpenRouter — proxy doesn't pass include_reasoning,
        // so reasoning_content is not returned. Direct routes do return reasoning_content.
        if (lower.contains("opencode go") || lower.contains("openrouter")) && lower.contains("minimax") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false
            )
        }
        // MiniMax (direct/SiliconFlow/Pro) — reasoning_content + native tool calls
        if lower.contains("minimax") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true
            )
        }
        // Grok (x.ai) — reasoning_content + native tool calls when accessed directly.
        // OpenRouter does not pass include_reasoning, so Grok via OpenRouter has no reasoning_content.
        if lower.contains("openrouter") && lower.contains("grok") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false
            )
        }
        // Grok (direct/x.ai) — reasoning_content + native tool calls
        if lower.contains("grok") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true
            )
        }
        // Claude / Sonnet (Anthropic via OpenRouter) — no reasoning_content, native tool calls
        if lower.contains("claude") || lower.contains("sonnet") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false
            )
        }
        // Ling-flash — flash variant, no reasoning_content; non-flash Ling has it
        if lower.contains("ling") && lower.contains("flash") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false
            )
        }
        // Ling (SiliconFlow/InclusionAI) — reasoning_content + native tool calls
        if lower.contains("ling") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true
            )
        }
        // MiMo (OpenCode Go) — reasoning_content + native tool calls
        if lower.contains("mimo") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true
            )
        }
        // Nemotron (Nvidia) — reasoning_content + native tool calls (thinking model)
        if lower.contains("nemotron") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true
            )
        }
        // Gemma-4 (thinking model) — reasoning_content + native tool calls
        if lower.contains("gemma-4") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true
            )
        }
        // Gemma-2, Gemma-3, Gemma-3n — no reasoning_content, XML tool calls
        if lower.contains("gemma") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                requiresReasoningContent: false
            )
        }
        return ModelFormatConfig(
            supportsReasoningContent: false,
            requiresReasoningContent: false
        )
    }
}
