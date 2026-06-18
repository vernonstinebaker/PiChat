import Foundation

let activityStreamOnlyTextSignature = "pichat.activity_stream_only"

public struct TextContent: Codable, Sendable, Equatable {
    public var text: String
    public var textSignature: String?

    public init(text: String, textSignature: String? = nil) {
        self.text = text
        self.textSignature = textSignature
    }
}

public struct ThinkingContent: Codable, Sendable, Equatable {
    public var thinking: String
    public var signature: String?

    public init(thinking: String, signature: String? = nil) {
        self.thinking = thinking
        self.signature = signature
    }
}

public struct ToolCallBlock: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var arguments: [String: JSONValue]

    public init(id: String, name: String, arguments: [String: JSONValue]) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

public struct ImageContent: Codable, Sendable, Equatable {
    public var data: String
    public var mimeType: String

    public init(data: String, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }
}

public enum MessageContent: Codable, Sendable, Equatable {
    case text(TextContent)
    case thinking(ThinkingContent)
    case toolCall(ToolCallBlock)
    case image(ImageContent)

    enum CodingKeys: String, CodingKey {
        case type
        case text
        case textSignature
        case thinking
        case thinkingSignature
        case id
        case name
        case arguments
        case data
        case mimeType
    }

    enum ContentType: String, Codable {
        case text, thinking, toolCall = "tool_call", image
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(ContentType.self, forKey: .type)
        switch type {
        case .text:
            let text = try container.decode(String.self, forKey: .text)
            let sig = try container.decodeIfPresent(String.self, forKey: .textSignature)
            self = .text(TextContent(text: text, textSignature: sig))
        case .thinking:
            let thinking = try container.decode(String.self, forKey: .thinking)
            let sig = try container.decodeIfPresent(String.self, forKey: .thinkingSignature)
            self = .thinking(ThinkingContent(thinking: thinking, signature: sig))
        case .toolCall:
            let id = try container.decode(String.self, forKey: .id)
            let name = try container.decode(String.self, forKey: .name)
            let arguments = try container.decode([String: JSONValue].self, forKey: .arguments)
            self = .toolCall(ToolCallBlock(id: id, name: name, arguments: arguments))
        case .image:
            let data = try container.decode(String.self, forKey: .data)
            let mimeType = try container.decode(String.self, forKey: .mimeType)
            self = .image(ImageContent(data: data, mimeType: mimeType))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .text(content):
            try container.encode(ContentType.text, forKey: .type)
            try container.encode(content.text, forKey: .text)
            try container.encodeIfPresent(content.textSignature, forKey: .textSignature)
        case let .thinking(content):
            try container.encode(ContentType.thinking, forKey: .type)
            try container.encode(content.thinking, forKey: .thinking)
            try container.encodeIfPresent(content.signature, forKey: .thinkingSignature)
        case let .toolCall(call):
            try container.encode(ContentType.toolCall, forKey: .type)
            try container.encode(call.id, forKey: .id)
            try container.encode(call.name, forKey: .name)
            try container.encode(call.arguments, forKey: .arguments)
        case let .image(image):
            try container.encode(ContentType.image, forKey: .type)
            try container.encode(image.data, forKey: .data)
            try container.encode(image.mimeType, forKey: .mimeType)
        }
    }
}
