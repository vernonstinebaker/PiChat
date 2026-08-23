import Foundation

// MARK: - Request Types

struct OpenAIRequestBody: Encodable {
    let model: String
    let messages: [OpenAIMessage]
    let maxTokens: Int?
    let temperature: Double?
    let stream: Bool
    let thinkingEnabled: Bool?
    let tools: [OpenAITool]?
    let toolChoice: String?

    enum CodingKeys: String, CodingKey {
        case model, messages, stream, temperature, tools
        case maxTokens = "max_tokens"
        case thinkingEnabled = "include_reasoning"
        case toolChoice = "tool_choice"
    }

    init(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions,
        visionDisabledModels: Set<String>,
        stream: Bool = true
    ) {
        self.model = model
        self.messages = sanitizeMessagesForOpenAI(messages).map { message in
            OpenAIMessage(message: message, modelID: model, visionDisabledModels: visionDisabledModels)
        }
        maxTokens = options.maxTokens
        temperature = options.temperature
        self.stream = stream
        let format = ModelFormatConfig.detect(for: model)
        let shouldIncludeReasoning = format.requiresReasoningContent
            || (options.thinkingEnabled && format.supportsReasoningContent)
        thinkingEnabled = if shouldIncludeReasoning {
            true
        } else {
            nil
        }
        if !tools.isEmpty {
            self.tools = tools.map(OpenAITool.init)
            toolChoice = options.toolChoice?.rawValue ?? "auto"
        } else {
            self.tools = nil
            toolChoice = nil
        }
    }
}

struct OpenAIMessage: Encodable {
    let role: String
    let content: OpenAIContent
    let toolCalls: [OpenAIToolCallRef]?
    let toolCallID: String?

    enum CodingKeys: String, CodingKey {
        case role, content
        case toolCalls = "tool_calls"
        case toolCallID = "tool_call_id"
    }

    init(message: Message, modelID: String = "", visionDisabledModels: Set<String> = []) {
        role = message.role.rawValue
        toolCallID = message.toolCallID

        let toolCallBlocks = message.content.compactMap { block -> ToolCallBlock? in
            if case let .toolCall(tc) = block, isValidToolCall(tc) {
                return tc
            }
            return nil
        }

        let textParts = message.content.compactMap { block -> String? in
            if case let .text(t) = block, t.textSignature != activityStreamOnlyTextSignature {
                return t.text
            }
            return nil
        }
        let hasImage = message.content.contains(where: {
            if case .image = $0 {
                return true
            }
            return false
        })
        let visionDisabled = !modelID.isEmpty && visionDisabledModels.contains(modelID)
        let imageParts: [OpenAIContentPart] = if hasImage, visionDisabled {
            []
        } else {
            message.content.compactMap { block -> OpenAIContentPart? in
                if case let .image(img) = block {
                    return .imageUrl(url: "data:\(img.mimeType);base64,\(img.data)")
                }
                return nil
            }
        }

        if imageParts.isEmpty, textParts.isEmpty, !toolCallBlocks.isEmpty {
            content = .null
        } else if imageParts.isEmpty {
            var text = textParts.joined(separator: "\n\n")
            if hasImage, visionDisabled {
                if !text.isEmpty {
                    text += "\n\n[Image attachment omitted: this model does not support image input]"
                } else {
                    text = "[Image attachment omitted: this model does not support image input]"
                }
            }
            content = .text(text)
        } else {
            var parts: [OpenAIContentPart] = []
            if !textParts.isEmpty {
                parts.append(.text(textParts.joined(separator: "\n\n")))
            }
            parts.append(contentsOf: imageParts)
            content = .parts(parts)
        }

        if !toolCallBlocks.isEmpty {
            toolCalls = toolCallBlocks.map { tc in
                OpenAIToolCallRef(
                    id: tc.id,
                    name: tc.name,
                    arguments: encodeArguments(tc.arguments)
                )
            }
        } else {
            toolCalls = nil
        }
    }
}

private func sanitizeMessagesForOpenAI(_ messages: [Message]) -> [Message] {
    var validToolCallIDs = Set<String>()
    var sanitized: [Message] = []

    for message in messages {
        if message.role == .tool {
            guard
                let toolCallID = message.toolCallID,
                validToolCallIDs.contains(toolCallID) else
            {
                continue
            }
            sanitized.append(message)
            continue
        }

        var copy = message
        copy.content = message.content.compactMap { block in
            if case let .text(text) = block, text.textSignature == activityStreamOnlyTextSignature {
                return nil
            }
            guard case let .toolCall(call) = block else { return block }
            guard isValidToolCall(call) else { return nil }
            validToolCallIDs.insert(call.id)
            return block
        }

        if copy.role == .assistant, copy.content.isEmpty {
            continue
        }

        sanitized.append(copy)
    }

    return sanitized
}

private func isValidToolCall(_ call: ToolCallBlock) -> Bool {
    !call.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !call.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

func encodeArguments(_ args: [String: JSONValue]) -> String {
    let dict = args.compactMapValues { value -> JSONValue? in value }
    guard let data = try? JSONEncoder().encode(dict) else { return "{}" }
    return String(data: data, encoding: .utf8) ?? "{}"
}

enum OpenAIContent: Encodable {
    case null
    case text(String)
    case parts([OpenAIContentPart])

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .text(t):
            try container.encode(t)
        case let .parts(p):
            try container.encode(p)
        }
    }
}

enum OpenAIContentPart: Encodable {
    case text(String)
    case imageUrl(url: String)

    enum CodingKeys: String, CodingKey {
        case type, text, imageUrl = "image_url"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .text(t):
            try container.encode("text", forKey: .type)
            try container.encode(t, forKey: .text)
        case let .imageUrl(url):
            try container.encode("image_url", forKey: .type)
            try container.encode(["url": url, "detail": "auto"], forKey: .imageUrl)
        }
    }
}

struct OpenAIToolCallRef: Encodable {
    let id: String
    let type = "function"
    let function: OpenAIFunctionRef

    struct OpenAIFunctionRef: Encodable {
        let name: String
        let arguments: String
    }

    init(id: String, name: String, arguments: String) {
        self.id = id
        function = OpenAIFunctionRef(name: name, arguments: arguments)
    }
}

struct OpenAITool: Encodable {
    let type = "function"
    let function: OpenAIFunction

    struct OpenAIFunction: Encodable {
        let name: String
        let description: String
        let parameters: [String: JSONValue]
    }

    init(_ def: ToolDefinition) {
        function = OpenAIFunction(
            name: def.name,
            description: def.description,
            parameters: def.normalizedInputSchema
        )
    }
}

// MARK: - Streaming Response Types

struct CompletionChunk: Decodable {
    let model: String?
    let choices: [ChunkChoice]?
    let usage: RawUsage?
}

struct ChunkChoice: Decodable {
    let delta: ChunkDelta
    let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case delta
        case finishReason = "finish_reason"
    }
}

struct ChunkDelta: Decodable {
    let content: String?
    let reasoning: String?
    let toolCalls: [ToolCallDelta]?

    enum CodingKeys: String, CodingKey {
        case content
        case reasoning = "reasoning_content"
        case toolCalls = "tool_calls"
    }
}

struct ToolCallDelta: Decodable {
    let id: String?
    let index: Int?
    let function: ToolCallFunctionDelta?
}

struct ToolCallFunctionDelta: Decodable {
    let name: String?
    let arguments: String?
}

// MARK: - Non-Streaming Response Types

struct NonStreamingCompletionResponse: Decodable {
    let choices: [NonStreamingChoice]?
}

struct NonStreamingChoice: Decodable {
    let message: NonStreamingMessage
}

struct NonStreamingMessage: Decodable {
    let toolCalls: [NonStreamingToolCall]?

    enum CodingKeys: String, CodingKey {
        case toolCalls = "tool_calls"
    }
}

struct NonStreamingToolCall: Decodable {
    let id: String
    let function: NonStreamingFunction
}

struct NonStreamingFunction: Decodable {
    let name: String
    let arguments: String
}

// MARK: - Shared Response Types

struct RawUsage: Decodable {
    let promptTokens: Int
    let completionTokens: Int?
    let totalTokens: Int
    let cachedTokens: Int

    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
        case promptTokensDetails = "prompt_tokens_details"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        promptTokens = try container.decode(Int.self, forKey: .promptTokens)
        completionTokens = try container.decodeIfPresent(Int.self, forKey: .completionTokens)
        totalTokens = try container.decode(Int.self, forKey: .totalTokens)
        let details = try container.decodeIfPresent(RawPromptTokensDetails.self, forKey: .promptTokensDetails)
        cachedTokens = details?.cachedTokens ?? 0
    }
}

private struct RawPromptTokensDetails: Decodable {
    let cachedTokens: Int?

    enum CodingKeys: String, CodingKey {
        case cachedTokens = "cached_tokens"
    }
}

// MARK: - Stream Error Types

struct StreamErrorResponse: Decodable {
    let error: StreamError
}

struct StreamError: Decodable {
    let message: String
    let type: String?
}
