import Foundation

public struct StreamOptions: Sendable {
    public var temperature: Double?
    public var maxTokens: Int?
    public var thinkingEnabled: Bool
    public var toolChoice: ToolChoice?
    public var headers: [String: String]
    public var visionDisabledModels: Set<String>

    public init(
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        thinkingEnabled: Bool = false,
        toolChoice: ToolChoice? = nil,
        headers: [String: String] = [:],
        visionDisabledModels: Set<String> = []
    ) {
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.thinkingEnabled = thinkingEnabled
        self.toolChoice = toolChoice
        self.headers = headers
        self.visionDisabledModels = visionDisabledModels
    }
}

/// Returns true when `message` indicates a vision-unsupported API error.
public func isVisionUnsupportedError(_ message: String) -> Bool {
    let lower = message.lowercased()
    let patterns = [
        "does not support image",
        "doesn't support image",
        "image input not supported",
        "no endpoints found that support image input",
        "vision not supported",
        "multimodal not supported",
        "not a multimodal model",
        "image_url",
    ]
    for pattern in patterns {
        if lower.contains(pattern) {
            // "image_url" needs a secondary check
            if pattern == "image_url" {
                if lower.contains("not supported") || lower.contains("unsupported") {
                    return true
                }
                continue
            }
            return true
        }
    }
    return false
}

public enum ToolChoice: String, Codable, Sendable {
    case auto
    case required
    case none
}

public protocol Provider: Sendable {
    var name: String { get }
    var api: String { get }
    var modelID: String { get }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error>
}
