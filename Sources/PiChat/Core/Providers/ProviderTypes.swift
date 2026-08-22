import Foundation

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

// MARK: - Provider Errors

public enum ProviderError: LocalizedError, Sendable {
    case invalidURL
    case noConnection(endpoint: String)
    case httpError(statusCode: Int, message: String, retryAfter: TimeInterval? = nil)
    case encodingError(Error)
    case networkError(Error)
    case apiError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: "Invalid server URL"
        case let .noConnection(endpoint): "Cannot connect to \(endpoint)"
        case let .httpError(code, msg, _): "HTTP \(code): \(msg)"
        case let .encodingError(err): "Encoding error: \(err.localizedDescription)"
        case let .networkError(err): "Network error: \(err.localizedDescription)"
        case let .apiError(msg): "API error: \(msg)"
        }
    }
}
