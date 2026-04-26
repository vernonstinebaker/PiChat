import Foundation

public struct ModelFormatConfig: Sendable {
    public let supportsReasoningContent: Bool
    public let toolCallFormat: ToolCallFormat

    public enum ToolCallFormat: Sendable {
        case nativeAPI
        case xmlTags
        case glmFunctionCall
    }

    public static func detect(for modelID: String) -> ModelFormatConfig {
        let lower = modelID.lowercased()

        if lower.contains("phi-4") || lower.contains("phi4") {
            return ModelFormatConfig(supportsReasoningContent: true, toolCallFormat: .nativeAPI)
        }
        if lower.contains("qwen3.") || lower.contains("qwen3-") {
            return ModelFormatConfig(supportsReasoningContent: false, toolCallFormat: .nativeAPI)
        }
        if lower.contains("glm-4") || lower.contains("glm4") || lower.contains("z.ai/glm") {
            return ModelFormatConfig(supportsReasoningContent: false, toolCallFormat: .glmFunctionCall)
        }
        if lower.contains("gemma") {
            return ModelFormatConfig(supportsReasoningContent: false, toolCallFormat: .xmlTags)
        }
        return ModelFormatConfig(supportsReasoningContent: false, toolCallFormat: .xmlTags)
    }
}
