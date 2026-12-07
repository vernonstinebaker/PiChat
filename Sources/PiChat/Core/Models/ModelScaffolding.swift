import Foundation

/// Harness-behavior profile for a model: how much scaffolding its prompt,
/// compaction, MCP schema delivery, and context meter get. This is separate
/// from `ModelFormatConfig`, which describes the wire format.
public struct ModelScaffolding: Sendable, Equatable {
    public enum Guidance: String, Sendable {
        case descriptive
        case guided
    }

    public let guidance: Guidance
    public let promptAddendum: String
    public let compactionCeiling: Double
    public let mcpSchemaCap: Int?
    public let meterDetail: ContextMeter.Detail

    /// First match wins: a local deployment stays guided even when its model
    /// name belongs to a frontier family, and anything unrecognized gets the
    /// safe guided default.
    public static func detect(for modelID: String) -> ModelScaffolding {
        let lower = modelID.lowercased()
        if localPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return guidedProfile
        }
        if frontierFamilies.contains(where: { lower.contains($0) }) {
            return descriptiveProfile
        }
        return guidedProfile
    }

    /// Short posture guidance for models that need a tighter harness. No
    /// workflow steps: the model still decides how to work.
    static let guidedAddendum = """
    Guidance for this model: act one step at a time and keep each tool result small. \
    Prefer read/grep over shell for inspection. If the meter nears the compaction \
    threshold, use the context tool to prune older messages. When a tool fails, \
    change the approach instead of repeating the same call.
    """

    private static let localPrefixes = [
        "mlx-community/",
        "lmstudio-community/",
        "prism-ml/",
        "atomicchat/"
    ]

    private static let frontierFamilies = [
        "claude", "sonnet", "opus", "gpt", "gemini", "grok",
        "deepseek-v4-pro", "glm-5", "minimax-m3", "kimi-k2", "mimo"
    ]

    private static let descriptiveProfile = ModelScaffolding(
        guidance: .descriptive,
        promptAddendum: "",
        compactionCeiling: 1.0,
        mcpSchemaCap: nil,
        meterDetail: .full
    )

    private static let guidedProfile = ModelScaffolding(
        guidance: .guided,
        promptAddendum: guidedAddendum,
        compactionCeiling: 0.70,
        mcpSchemaCap: 4,
        meterDetail: .short
    )
}
