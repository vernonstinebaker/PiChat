import Foundation

public struct ModelFormatConfig: Sendable {
    public let supportsReasoningContent: Bool
    public let usesThinkTags: Bool
    public let injectThinkInstruction: Bool
    public let toolCallFormat: ToolCallFormat

    public enum ToolCallFormat: Sendable {
        case nativeAPI
        case xmlTags
        case glmFunctionCall
    }

    public static func detect(for modelID: String) -> ModelFormatConfig {
        let lower = modelID.lowercased()

        if lower.contains("phi-4") || lower.contains("phi4") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                usesThinkTags: false,
                injectThinkInstruction: false,
                toolCallFormat: .nativeAPI
            )
        }

        if lower.contains("qwen3.") || lower.contains("qwen3-") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                usesThinkTags: false,
                injectThinkInstruction: true,
                toolCallFormat: .nativeAPI
            )
        }

        if lower.contains("glm-4") || lower.contains("glm4") || lower.contains("z.ai/glm") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                usesThinkTags: false,
                injectThinkInstruction: true,
                toolCallFormat: .glmFunctionCall
            )
        }

        if lower.contains("gemma") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                usesThinkTags: false,
                injectThinkInstruction: true,
                toolCallFormat: .xmlTags
            )
        }

        return ModelFormatConfig(
            supportsReasoningContent: false,
            usesThinkTags: false,
            injectThinkInstruction: true,
            toolCallFormat: .xmlTags
        )
    }

    public func buildThinkingInstruction() -> String {
        guard injectThinkInstruction else { return "" }
        return """
        \nIMPORTANT: Before giving your final answer, wrap ALL your step-by-step reasoning in <think>...</think> tags.
        Example: <think>Let me think about this. First, ...</think> The answer is 42.
        """
    }
}
