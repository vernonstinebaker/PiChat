import Foundation

/// Wraps an MCP server tool as a PiChat `Tool`.
public struct MCPClientTool: Tool {
    public let definition: ToolDefinition
    private let client: MCPClient
    private let rawName: String

    public init(info: MCPToolInfo, client: MCPClient, prefix: String = "") {
        self.client = client
        rawName = info.name
        let trimmedPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmedPrefix.isEmpty ? info.name : "\(trimmedPrefix)__\(info.name)"
        definition = ToolDefinition(
            name: resolvedName,
            description: info.description.isEmpty ? info.name : info.description,
            inputSchema: info.inputSchema
        )
    }

    public func execute(_ toolCall: ToolCall) async throws -> String {
        try await executeOutput(toolCall).content
    }

    public func executeOutput(_ toolCall: ToolCall) async throws -> ToolOutput {
        let arguments: [String: JSONValue] = if toolCall.argumentsJSON.isEmpty || toolCall.argumentsJSON == "{}" {
            [:]
        } else if
            let data = toolCall.argumentsJSON.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([String: JSONValue].self, from: data)
        {
            decoded
        } else {
            [:]
        }
        return try await client.callToolOutput(name: rawName, arguments: arguments)
    }
}
