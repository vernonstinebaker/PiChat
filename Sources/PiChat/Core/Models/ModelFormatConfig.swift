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
            return ModelFormatConfig(
                supportsReasoningContent: true,
                requiresReasoningContent: true,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        if
            lower.contains("deepseek-r1") || lower.contains("deepseek/r1")
            || ((lower.contains("deepseek-v4") || lower.contains("deepseek/v4")) && !lower.contains("flash"))
        {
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
