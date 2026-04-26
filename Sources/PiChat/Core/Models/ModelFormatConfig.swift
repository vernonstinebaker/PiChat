import Foundation

public struct ModelFormatConfig: Sendable {
    public let supportsReasoningContent: Bool
    public let toolCallStrategy: ToolCallParsingStrategy

    public static func detect(for modelID: String) -> ModelFormatConfig {
        let lower = modelID.lowercased()

        if lower.contains("phi-4") || lower.contains("phi4") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        if lower.contains("qwen3.") || lower.contains("qwen3-") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                toolCallStrategy: NativeToolCallStrategy()
            )
        }
        if lower.contains("glm-4") || lower.contains("glm4") || lower.contains("z.ai/glm") {
            return ModelFormatConfig(
                supportsReasoningContent: true,
                toolCallStrategy: XMLToolCallStrategy()
            )
        }
        if lower.contains("gemma") {
            return ModelFormatConfig(
                supportsReasoningContent: false,
                toolCallStrategy: XMLToolCallStrategy()
            )
        }
        return ModelFormatConfig(
            supportsReasoningContent: false,
            toolCallStrategy: XMLToolCallStrategy()
        )
    }
}
