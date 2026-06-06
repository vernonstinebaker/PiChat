import Foundation

/// Structured error type with actionable context for the agent runtime.
public enum PiChatError: LocalizedError, Sendable {
    /// Provider/API error with provider name and message.
    case provider(name: String, message: String)
    /// Tool execution error with tool name and message.
    case tool(name: String, message: String)
    /// Authentication/configuration error.
    case auth(message: String)
    /// Configuration error.
    case config(message: String)
    /// Session persistence error.
    case session(message: String)
    /// Validation error.
    case validation(message: String)
    /// Generic API error.
    case api(message: String)

    public var errorDescription: String? {
        switch self {
        case let .provider(name, message):
            "[\(name)] \(message)"
        case let .tool(name, message):
            "Tool '\(name)': \(message)"
        case let .auth(message):
            "Auth error: \(message)"
        case let .config(message):
            "Config error: \(message)"
        case let .session(message):
            "Session error: \(message)"
        case let .validation(message):
            "Validation error: \(message)"
        case let .api(message):
            "API error: \(message)"
        }
    }

    /// Wrap a generic error with tool context.
    public static func wrapToolError(_ error: Error, toolName: String) -> PiChatError {
        .tool(name: toolName, message: error.localizedDescription)
    }

    /// Wrap a generic error with provider context.
    public static func wrapProviderError(_ error: Error, providerName: String) -> PiChatError {
        wrapProviderError(error, providerName: providerName, baseURL: nil)
    }

    /// Wrap a generic error with provider and base URL context.
    /// When the underlying error is a `URLError`, the base URL is appended
    /// to the message so users can see which endpoint failed.
    public static func wrapProviderError(_ error: Error, providerName: String, baseURL: URL?) -> PiChatError {
        var message = error.localizedDescription
        if error is URLError, let baseURL {
            message += " (endpoint: \(baseURL.absoluteString))"
        }
        return .provider(name: providerName, message: message)
    }
}
