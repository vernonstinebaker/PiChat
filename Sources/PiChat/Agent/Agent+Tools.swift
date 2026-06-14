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
        let asksForToolInventory = latestUserText.contains("tools available")
            || latestUserText.contains("available tools")
            || latestUserText.contains("what tools")
            || latestUserText.contains("which tools")
        let latestUserTokens = meaningfulToolFilterTokens(in: latestUserText)
        let recentTokens = meaningfulToolFilterTokens(in: recentContext)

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

            if asksForToolInventory {
                return definition
            }

            let normalizedName = definition.name.replacingOccurrences(of: "__", with: " ").lowercased()
            let description = definition.description.lowercased()
            let serverPrefix = definition.name
                .split(separator: "_", maxSplits: 1, omittingEmptySubsequences: true)
                .first?
                .replacingOccurrences(of: "__", with: "")
                .lowercased() ?? ""
            let toolTokens = meaningfulToolFilterTokens(in: "\(normalizedName) \(description)")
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

            if !latestUserTokens.isDisjoint(with: toolTokens) || !recentTokens.isDisjoint(with: toolTokens) {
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

private let toolFilterStopWords: Set<String> = [
    "all", "and", "are", "available", "call", "can", "could", "create", "delete", "for", "from", "get", "give",
    "have", "list", "make", "mcp", "need", "please", "read", "show", "tell", "that", "the", "this", "tool",
    "tools", "update", "use", "using", "what", "which", "with", "write", "you"
]

private func meaningfulToolFilterTokens(in text: String) -> Set<String> {
    Set(text
        .lowercased()
        .split { !$0.isLetter && !$0.isNumber }
        .map(String.init)
        .filter { $0.count > 2 && !toolFilterStopWords.contains($0) })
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
