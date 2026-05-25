import Foundation

// MARK: - Chat Stream Chunk

public struct ChatStreamChunk: Sendable {
    public let deltaReasoning: String?
    public let deltaContent: String?
    public let usage: ChatUsage?
    public let errorMessage: String?
    public let toolCalls: [ToolCall]?
    public let finishReason: String?

    public init(
        deltaReasoning: String? = nil,
        deltaContent: String? = nil,
        usage: ChatUsage? = nil,
        errorMessage: String? = nil,
        toolCalls: [ToolCall]? = nil,
        finishReason: String? = nil
    ) {
        self.deltaReasoning = deltaReasoning
        self.deltaContent = deltaContent
        self.usage = usage
        self.errorMessage = errorMessage
        self.toolCalls = toolCalls
        self.finishReason = finishReason
    }
}

// MARK: - Chat Usage

public struct ChatUsage: Codable, Sendable, Equatable {
    public let promptTokens: Int
    public let completionTokens: Int
    public let totalTokens: Int

    public init(promptTokens: Int, completionTokens: Int, totalTokens: Int) {
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.totalTokens = totalTokens
    }
}

// MARK: - Chat Completion Request

public struct ChatCompletionRequest: Codable, Sendable {
    public var model: String
    public var messages: [ChatMessage]
    public var maxTokens: Int?
    public var temperature: Double?
    public var stream: Bool?
    public var thinkingEnabled: Bool?
    public var tools: [ToolDefinition]?
    public var toolChoice: String?

    enum CodingKeys: String, CodingKey {
        case model, messages, stream, temperature, tools
        case maxTokens = "max_tokens"
        case thinkingEnabled = "include_reasoning"
        case toolChoice = "tool_choice"
    }

    public init(
        model: String,
        messages: [ChatMessage],
        maxTokens: Int? = nil,
        temperature: Double? = nil,
        stream: Bool? = nil,
        thinkingEnabled: Bool? = nil,
        tools: [ToolDefinition]? = nil,
        toolChoice: String? = nil
    ) {
        self.model = model
        self.messages = messages
        self.maxTokens = maxTokens
        self.temperature = temperature
        self.stream = stream
        self.thinkingEnabled = thinkingEnabled
        self.tools = tools
        self.toolChoice = toolChoice
    }
}

// MARK: - Tool Definition

public struct ToolDefinition: Codable, Hashable, Sendable, Equatable {
    public let name: String
    public let description: String
    public let inputSchema: [String: JSONValue]

    public init(name: String, description: String, inputSchema: [String: JSONValue] = [:]) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }

    var normalizedInputSchema: [String: JSONValue] {
        guard inputSchema.isEmpty else { return inputSchema }
        return [
            "type": .string("object"),
            "properties": .object([:]),
            "required": .array([])
        ]
    }
}

// MARK: - Tool Call

public struct ToolCall: Codable, Hashable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let argumentsJSON: String

    public init(id: String, name: String, argumentsJSON: String) {
        self.id = id
        self.name = name
        self.argumentsJSON = argumentsJSON
    }
}

// MARK: - LLM Provider Protocol

public protocol LLMProvider: Sendable {
    func stream(_ request: ChatCompletionRequest) -> AsyncThrowingStream<ChatStreamChunk, Error>
}

// MARK: - Provider Errors

public enum ProviderError: LocalizedError, Sendable {
    case invalidURL
    case noConnection
    case httpError(statusCode: Int, message: String)
    case encodingError(Error)
    case networkError(Error)
    case apiError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: "Invalid server URL"
        case .noConnection: "Cannot connect to server"
        case let .httpError(code, msg): "HTTP \(code): \(msg)"
        case let .encodingError(err): "Encoding error: \(err.localizedDescription)"
        case let .networkError(err): "Network error: \(err.localizedDescription)"
        case let .apiError(msg): "API error: \(msg)"
        }
    }
}
