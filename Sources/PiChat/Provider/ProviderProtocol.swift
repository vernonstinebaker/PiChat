import Foundation

public struct StreamOptions: Sendable {
    public var temperature: Double?
    public var maxTokens: Int?
    public var includeReasoning: Bool
    public var toolChoice: ToolChoice?
    public var headers: [String: String]

    public init(
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        includeReasoning: Bool = false,
        toolChoice: ToolChoice? = nil,
        headers: [String: String] = [:]
    ) {
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.includeReasoning = includeReasoning
        self.toolChoice = toolChoice
        self.headers = headers
    }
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
