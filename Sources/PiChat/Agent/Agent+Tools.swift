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
        guard !allTools.isEmpty else { return [] }

        let latestUserText = requestMessages.last(where: { $0.role == .user })?.contentText.lowercased() ?? ""
        let recentContext = requestMessages.suffix(6)
            .map(\.contentText)
            .joined(separator: "\n")
            .lowercased()
        let fullUserContext = requestMessages
            .filter { $0.role == .user }
            .map(\.contentText)
            .joined(separator: "\n")
            .lowercased()
        let explicitMCPRequest = latestUserText.contains("mcp")
        let asksForToolInventory = latestUserText.contains("tools available")
            || latestUserText.contains("available tools")
            || latestUserText.contains("what tools")
            || latestUserText.contains("which tools")

        return allTools.compactMap { tool in
            let definition = tool.definition

            // Built-in tools stay available every turn.
            guard definition.name.contains("__") else {
                return definition
            }

            // MCP tools are filtered per-turn using cheap lexical matching.
            guard !latestUserText.isEmpty else {
                return nil
            }

            if explicitMCPRequest || asksForToolInventory {
                return definition
            }

            let normalizedName = definition.name.replacingOccurrences(of: "__", with: " ").lowercased()
            let description = definition.description.lowercased()
            let serverPrefix = definition.name
                .split(separator: "_", maxSplits: 1, omittingEmptySubsequences: true)
                .first?
                .replacingOccurrences(of: "__", with: "")
                .lowercased() ?? ""
            let nameTokens = normalizedName.split(separator: " ").filter { $0.count > 2 }
            let descriptionTokens = description.split(separator: " ").filter { $0.count > 3 }
            let serverWasMentioned = !serverPrefix.isEmpty
                && (latestUserText.contains(serverPrefix)
                    || recentContext.contains(serverPrefix)
                    || fullUserContext.contains(serverPrefix))

            if serverWasMentioned {
                return definition
            }

            if latestUserText.contains(normalizedName) || recentContext.contains(normalizedName) {
                return definition
            }

            if nameTokens.contains(where: { latestUserText.contains($0) || recentContext.contains($0) }) {
                return definition
            }

            if descriptionTokens.contains(where: { latestUserText.contains($0) }) {
                return definition
            }

            return nil
        }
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

private func encodeToolCallArguments(_ args: [String: JSONValue]) -> String {
    guard let data = try? JSONEncoder().encode(args) else { return "{}" }
    return String(data: data, encoding: .utf8) ?? "{}"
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

func parseArgumentsJSON(_ json: String) -> [String: JSONValue] {
    guard
        let data = json.data(using: .utf8),
        let dict = try? JSONDecoder().decode([String: JSONValue].self, from: data) else
    {
        return [:]
    }
    return dict
}
