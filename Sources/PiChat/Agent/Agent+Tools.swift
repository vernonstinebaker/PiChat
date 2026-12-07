import Foundation

extension Agent {
    func parseToolCalls(_ streamCalls: [StreamToolCall], assistantMessageID: UUID) -> [ToolCall] {
        guard !streamCalls.isEmpty else {
            return parseXMLToolCallsFromMessages(assistantMessageID: assistantMessageID)
        }
        return streamCalls.filter(\.hasValidIdentity).map { tc in
            ToolCall(id: tc.id, name: tc.name, argumentsJSON: tc.argumentsJSON)
        }
    }

    func filteredToolDefinitions(for requestMessages: [Message]) -> [ToolDefinition] {
        let allTools = tools.allTools()
        agentLog.debug("filteredToolDefinitions: \(allTools.count) total tools registered")
        guard !allTools.isEmpty else { return [] }

        var builtinDefs = allTools.compactMap { tool -> ToolDefinition? in
            tool.definition.name.contains("__") ? nil : tool.definition
        }
        if config.contextToolEnabled, !builtinDefs.contains(where: { $0.name == contextToolDefinition.name }) {
            builtinDefs.append(contextToolDefinition)
        }
        let mcpTools = allTools.filter { $0.definition.name.contains("__") }
        let mcpByName = Dictionary(uniqueKeysWithValues: mcpTools.map {
            ($0.definition.name.lowercased(), $0.definition)
        })

        func emit(_ mcpDefs: [ToolDefinition]) -> [ToolDefinition] {
            rankToolDefinitions(builtinDefs + mcpDefs)
        }

        let context = ToolMatchContext(messages: requestMessages)
        guard !context.isEmpty else {
            return emit([])
        }

        if context.latestUserText.isToolInventoryRequest {
            return emit([])
        }

        let index = MCPToolKeywordIndex(tools: mcpTools.map(\.definition))
        let ranked = index.rankedCandidates(for: context)
        let exactNames = index.exactNameMentions(in: context)

        var selected = exposedMCPNames
        selected.formUnion(context.recentToolNames.filter { mcpByName[$0] != nil })
        selected.formUnion(exactNames)

        let cap = config.maxMCPSchemasPerRequest
        if selected.count < cap {
            let newcomers = ranked.map(\.name).filter { !selected.contains($0) }
            selected.formUnion(newcomers.prefix(cap - selected.count))
        }

        exposedMCPNames.formUnion(selected)

        let mcpDefs = selected.compactMap { mcpByName[$0] }
        agentLog.debug(
            "filteredToolDefinitions: \(mcpTools.count) MCP tools, exposing \(mcpDefs.count): \(mcpDefs.map(\.name).sorted().joined(separator: ", "))"
        )
        return emit(mcpDefs)
    }

    func parseXMLToolCallsFromMessages(assistantMessageID: UUID) -> [ToolCall] {
        var result: [ToolCall] = []
        for msg in messages where msg.role == .assistant && msg.id == assistantMessageID {
            for block in msg.content {
                if case let .text(text) = block {
                    let parsed = ToolCallParser.extract(from: text.text)
                    result.append(contentsOf: parsed)
                } else if case let .toolCall(toolCall) = block, toolCall.hasValidIdentity {
                    result.append(ToolCall(
                        id: toolCall.id,
                        name: toolCall.name,
                        argumentsJSON: encodeToolCallArguments(toolCall.arguments)
                    ))
                }
            }
        }
        return result
    }
}

struct StreamToolCall {
    var id: String
    var name: String
    var argumentsJSON: String

    var hasValidIdentity: Bool {
        isValidToolCallIdentity(id: id, name: name)
    }
}

extension ToolCallBlock {
    var hasValidIdentity: Bool {
        isValidToolCallIdentity(id: id, name: name)
    }
}

private let builtinEmissionOrder = [
    "read",
    "grep",
    "write",
    "edit",
    "shell",
    "context",
    "mcp_list",
    "delegate_to_agent"
]

func rankToolDefinitions(_ definitions: [ToolDefinition]) -> [ToolDefinition] {
    definitions.sorted { lhs, rhs in
        let lhsMCP = lhs.name.contains("__")
        let rhsMCP = rhs.name.contains("__")
        if lhsMCP != rhsMCP {
            return !lhsMCP
        }
        if !lhsMCP {
            let leftRank = builtinEmissionOrder.firstIndex(of: lhs.name) ?? Int.max
            let rightRank = builtinEmissionOrder.firstIndex(of: rhs.name) ?? Int.max
            if leftRank != rightRank {
                return leftRank < rightRank
            }
        }
        return lhs.name < rhs.name
    }
}

func isValidToolCallIdentity(id: String, name: String) -> Bool {
    !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

func encodeToolCallArguments(_ args: [String: JSONValue]) -> String {
    guard let data = try? JSONEncoder().encode(args) else { return "{}" }
    return String(data: data, encoding: .utf8) ?? "{}"
}

func parseArgumentsJSON(_ json: String) -> [String: JSONValue] {
    guard
        let data = json.data(using: .utf8),
        let dict = try? JSONDecoder().decode([String: JSONValue].self, from: data) else
    {
        return [:]
    }
    return dict
}
