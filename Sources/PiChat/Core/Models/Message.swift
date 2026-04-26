import Foundation

public struct ChatMessage: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var role: String
    public var content: String
    public var reasoningContent: String?
    public var toolCalls: [ToolCall]?
    public var toolCallId: String?
    public var toolName: String?
    public var images: [ImageAttachment]?

    enum CodingKeys: String, CodingKey {
        case role, content
        case reasoningContent = "reasoning_content"
        case toolCalls = "tool_calls"
        case toolCallId = "tool_call_id"
        case toolName = "tool_name"
        case images
    }

    public init(
        id: UUID = UUID(),
        role: String,
        content: String,
        reasoningContent: String? = nil,
        toolCalls: [ToolCall]? = nil,
        toolCallId: String? = nil,
        toolName: String? = nil,
        images: [ImageAttachment]? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.reasoningContent = reasoningContent
        self.toolCalls = toolCalls
        self.toolCallId = toolCallId
        self.toolName = toolName
        self.images = images
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = UUID()
        role = try container.decode(String.self, forKey: .role)

        if let stringContent = try? container.decode(String.self, forKey: .content) {
            content = stringContent
            images = nil
        } else if let blocks = try? container.decode([VisionContentBlock].self, forKey: .content) {
            content = blocks.first(where: { $0.type == "text" })?.text ?? ""
            images = blocks.compactMap { block in
                guard
                    block.type == "image_url", let urlStr = block.image_url?.url,
                    urlStr.hasPrefix("data:"), let comma = urlStr.firstIndex(of: ",") else { return nil }
                let b64 = String(urlStr[urlStr.index(after: comma)...])
                let mime = String(urlStr[urlStr.startIndex ..< comma])
                    .replacingOccurrences(of: "data:", with: "")
                    .replacingOccurrences(of: ";base64", with: "")
                let format = mime.replacingOccurrences(of: "image/", with: "")
                guard let data = Data(base64Encoded: b64) else { return nil }
                return ImageAttachment(data: data, format: format)
            }
        } else {
            content = ""
            images = nil
        }

        reasoningContent = try container.decodeIfPresent(String.self, forKey: .reasoningContent)
        toolCalls = try container.decodeIfPresent([ToolCall].self, forKey: .toolCalls)
        toolCallId = try container.decodeIfPresent(String.self, forKey: .toolCallId)
        toolName = try container.decodeIfPresent(String.self, forKey: .toolName)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(role, forKey: .role)

        if let images, !images.isEmpty {
            var blocks: [VisionContentBlock] = []
            if !content.isEmpty {
                blocks.append(VisionContentBlock(type: "text", text: content))
            }
            for image in images {
                blocks.append(VisionContentBlock(
                    type: "image_url",
                    image_url: VisionContentBlock.ImageURL(url: image.dataURL)
                ))
            }
            try container.encode(blocks, forKey: .content)
        } else if let toolCallId {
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

private struct VisionContentBlock: Codable {
    let type: String
    var text: String?
    var image_url: ImageURL?

    struct ImageURL: Codable {
        let url: String
        var detail: String?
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
