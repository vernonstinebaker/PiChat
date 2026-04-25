import Foundation

public protocol Tool: Sendable {
    static var definition: ToolDefinition { get }
    func execute(_ toolCall: ToolCall) async throws -> String
}

public struct ToolRegistry: Sendable {
    private let tools: [String: any Tool]

    public init(tools: [any Tool]) {
        var dict: [String: any Tool] = [:]
        for tool in tools {
            dict[type(of: tool).definition.name] = tool
        }
        self.tools = dict
    }

    public func definitions() -> [ToolDefinition] {
        tools.values.map { type(of: $0).definition }
    }

    public func execute(toolCall: ToolCall) async throws -> String {
        guard let tool = tools[toolCall.name] else {
            throw ToolError.unknownTool(toolCall.name)
        }
        return try await tool.execute(toolCall)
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
