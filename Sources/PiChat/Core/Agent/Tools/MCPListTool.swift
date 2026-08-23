import Foundation

public struct MCPListTool: Tool {
    public let definition = ToolDefinition(
        name: "mcp_list",
        description: "List connected MCP tools by name and one-line description. "
            + "Call this when asked which tools or servers are available.",
        inputSchema: [
            "type": "object",
            "properties": [:],
            "required": []
        ]
    )

    private let mcpDefinitions: [ToolDefinition]

    public init(tools: [any Tool]) {
        mcpDefinitions = tools
            .map(\.definition)
            .filter { $0.name.contains("__") }
            .sorted { $0.name < $1.name }
    }

    public func execute(_ toolCall: ToolCall) async throws -> String {
        let truncator = ToolOutputTruncator()
        guard !mcpDefinitions.isEmpty else {
            return truncator.truncate("No MCP tools connected.")
        }

        var groups: [String: [ToolDefinition]] = [:]
        for definition in mcpDefinitions {
            let prefix: String = if let range = definition.name.range(of: "__") {
                String(definition.name[..<range.lowerBound])
            } else {
                definition.name
            }
            groups[prefix, default: []].append(definition)
        }

        var lines: [String] = []
        for prefix in groups.keys.sorted() {
            lines.append("\(prefix):")
            for definition in groups[prefix] ?? [] {
                let firstLine = definition.description
                    .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                    .first
                    .map(String.init) ?? definition.name
                lines.append("  \(definition.name) — \(firstLine)")
            }
        }
        return truncator.truncate(lines.joined(separator: "\n"))
    }
}
