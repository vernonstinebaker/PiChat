import Foundation

public protocol Tool: Sendable {
    var definition: ToolDefinition { get }
    func execute(_ toolCall: ToolCall) async throws -> String
    func executeOutput(_ toolCall: ToolCall) async throws -> ToolOutput
}

public extension Tool {
    func executeOutput(_ toolCall: ToolCall) async throws -> ToolOutput {
        try await ToolOutput(content: execute(toolCall))
    }
}

public struct ToolRegistry: Sendable {
    private var tools: [String: any Tool]

    public init(tools: [any Tool]) {
        var dict: [String: any Tool] = [:]
        for tool in tools {
            dict[tool.definition.name] = tool
        }
        self.tools = dict
    }

    public func definitions() -> [ToolDefinition] {
        tools.values.map(\.definition)
    }

    public func allTools() -> [any Tool] {
        Array(tools.values)
    }

    public func executeOutput(toolCall: ToolCall) async throws -> ToolOutput {
        guard let tool = tools[toolCall.name] else {
            throw ToolError.unknownTool(toolCall.name)
        }
        return try await tool.executeOutput(toolCall)
    }

    public static func defaultTools() -> ToolRegistry {
        ToolRegistry(tools: [
            ReadTool(),
            GrepTool(),
            WriteTool(),
            EditTool(),
            ShellTool()
        ])
    }
}

public struct CustomTool: Tool {
    public let definition: ToolDefinition
    private let handler: @Sendable (ToolCall) async throws -> String

    public init(definition: ToolDefinition, handler: @escaping @Sendable (ToolCall) async throws -> String) {
        self.definition = definition
        self.handler = handler
    }

    public func execute(_ toolCall: ToolCall) async throws -> String {
        try await handler(toolCall)
    }
}

public enum ToolError: LocalizedError, Sendable {
    case unknownTool(String)
    case executionFailed(Error)

    public var errorDescription: String? {
        switch self {
        case let .unknownTool(name): "Unknown tool: \(name)"
        case let .executionFailed(err): "Tool execution failed: \(err.localizedDescription)"
        }
    }
}

public enum ToolAbortError: LocalizedError, Sendable {
    case aborted
    case unexpectedCancellation

    public var errorDescription: String? {
        switch self {
        case .aborted: "Tool execution aborted"
        case .unexpectedCancellation: "Tool task cancelled unexpectedly"
        }
    }
}

public struct ToolApprovalDenialError: LocalizedError, Sendable {
    public let reason: String

    public init(reason: String) {
        self.reason = reason
    }

    public var errorDescription: String? {
        "Tool denied: \(reason)"
    }
}
