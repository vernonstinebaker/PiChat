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

        let context = ToolMatchContext(messages: requestMessages)
        guard !context.isEmpty else {
            return allTools.compactMap { tool in
                tool.definition.name.contains("__") ? nil : tool.definition
            }
        }

        let asksForInventory = context.latestUserText.isToolInventoryRequest
        let definitions = allTools.map(\.definition)
        let index = MCPToolKeywordIndex(tools: definitions)
        let keywordMatches = index.matchingToolNames(for: context)

        let result = allTools.compactMap { tool -> ToolDefinition? in
            let definition = tool.definition
            let name = definition.name.lowercased()

            // Built-in tools stay available every turn.
            guard definition.name.contains("__") else {
                return definition
            }

            if asksForInventory {
                return definition
            }

            // Keep recently-invoked MCP tools available across follow-up turns.
            if context.recentToolNames.contains(name) {
                return definition
            }

            if keywordMatches.contains(name) {
                return definition
            }

            return nil
        }

        let mcpTools = allTools.filter { $0.definition.name.contains("__") }
        let exposedMCPNames = result.filter { $0.name.contains("__") }.map(\.name)
        agentLog.debug(
            "filteredToolDefinitions: \(mcpTools.count) MCP tools, exposing \(exposedMCPNames.count): \(exposedMCPNames.joined(separator: ", "))"
        )
        return result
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
