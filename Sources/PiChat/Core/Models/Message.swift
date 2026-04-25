import Foundation

public struct ChatMessage: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var role: String
    public var content: String
    public var reasoningContent: String?
    public var toolCalls: [ToolCall]?
    public var toolCallId: String?
    public var toolName: String?

    enum CodingKeys: String, CodingKey {
        case role, content
        case reasoningContent = "reasoning_content"
        case toolCalls = "tool_calls"
        case toolCallId = "tool_call_id"
        case toolName = "tool_name"
    }

    public init(
        id: UUID = UUID(),
        role: String,
        content: String,
        reasoningContent: String? = nil,
        toolCalls: [ToolCall]? = nil,
        toolCallId: String? = nil,
        toolName: String? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.reasoningContent = reasoningContent
        self.toolCalls = toolCalls
        self.toolCallId = toolCallId
        self.toolName = toolName
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = UUID()
        role = try container.decode(String.self, forKey: .role)
        content = (try? container.decode(String.self, forKey: .content)) ?? ""
        reasoningContent = try container.decodeIfPresent(String.self, forKey: .reasoningContent)
        toolCalls = try container.decodeIfPresent([ToolCall].self, forKey: .toolCalls)
        toolCallId = try container.decodeIfPresent(String.self, forKey: .toolCallId)
        toolName = try container.decodeIfPresent(String.self, forKey: .toolName)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(role, forKey: .role)
        if let toolCallId {
            try container.encode(content, forKey: .content)
            try container.encode(toolCallId, forKey: .toolCallId)
            try container.encodeIfPresent(toolName, forKey: .toolName)
        } else if let toolCalls, !toolCalls.isEmpty {
            if content.isEmpty {
                try container.encodeNil(forKey: .content)
            } else {
                try container.encode(content, forKey: .content)
            }
            let wire = toolCalls.map(OpenAIWireToolCall.init)
            try container.encode(wire, forKey: .toolCalls)
        } else {
            try container.encode(content, forKey: .content)
            try container.encodeIfPresent(reasoningContent, forKey: .reasoningContent)
        }
    }
}

private struct OpenAIWireToolCall: Encodable {
    let id: String
    let type = "function"
    let function: OpenAIWireFunction

    struct OpenAIWireFunction: Encodable {
        let name: String
        let arguments: String
    }

    init(_ tc: ToolCall) {
        id = tc.id
        function = OpenAIWireFunction(name: tc.name, arguments: tc.argumentsJSON)
    }
}
