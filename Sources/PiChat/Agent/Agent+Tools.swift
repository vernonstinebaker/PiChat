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

        let context = ToolMatchContext(messages: requestMessages)
        guard !context.isEmpty else { return [] }

        let asksForInventory = context.latestUserText.isToolInventoryRequest
        let indexedTools = allTools.map {
            (definition: $0.definition, keywords: MCPToolKeywords(definition: $0.definition))
        }
        let exactNames = Set(
            indexedTools
                .filter { context.rawText.contains($0.definition.name.lowercased()) }
                .map { $0.definition.name.lowercased() }
        )
        let suppressedPrefixes = Set(
            indexedTools
                .filter { exactNames.contains($0.definition.name.lowercased()) }
                .compactMap(\.keywords.serverPrefix)
        )

        return allTools.compactMap { tool in
            let definition = tool.definition

            // Built-in tools stay available every turn.
            guard definition.name.contains("__") else {
                return definition
            }

            if asksForInventory {
                return definition
            }

            let keywords = MCPToolKeywords(definition: definition)
            let name = definition.name.lowercased()

            // Keep recently-invoked MCP tools available across follow-up turns.
            if context.recentToolNames.contains(name) {
                return definition
            }

            // Exact tool-name mention is the strongest signal (e.g. assistant planning names a tool).
            if exactNames.contains(name) {
                return definition
            }

            // Server prefix (e.g. "docs", "vk") exposes the whole server unless a specific
            // tool from that server was already named exactly.
            if
                let prefix = keywords.serverPrefix,
                !suppressedPrefixes.contains(prefix),
                context.rawText.contains(prefix)
            {
                return definition
            }

            if keywords.matches(tokens: context.tokens) {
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

// MARK: - Dynamic MCP tool keyword index

/// Searchable keywords derived dynamically from a single MCP tool's metadata.
/// No fixed stop-word list — relevance comes from the tool's own name and description.
private struct MCPToolKeywords {
    /// The server/category prefix before `__`, if any (e.g. "docs" in "docs__search").
    let serverPrefix: String?
    /// High-signal terms from the action part of the name (e.g. "search", "create", "task").
    let actionTerms: Set<String>
    /// Lower-signal terms from the description; require multiple matches.
    let weakTerms: Set<String>

    init(definition: ToolDefinition) {
        let name = definition.name.lowercased()

        var serverPrefix: String?
        var actionParts: [String] = []

        if let doubleRange = name.range(of: "__") {
            serverPrefix = String(name[..<doubleRange.lowerBound])
            let action = name[doubleRange.upperBound...]
            actionParts = String(action)
                .split { !$0.isLetter && !$0.isNumber }
                .map(String.init)
                .filter { $0.count >= 2 }
        } else {
            actionParts = name
                .split { !$0.isLetter && !$0.isNumber }
                .map(String.init)
                .filter { $0.count >= 2 }
        }

        self.serverPrefix = serverPrefix?.isEmpty == false ? serverPrefix : nil
        actionTerms = Set(actionParts)

        // Tokens from the description, excluding terms already covered by the name.
        let descriptionTerms = definition.description.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count >= 3 }
        var covered = actionTerms
        if let prefix = serverPrefix { covered.insert(prefix) }
        weakTerms = Set(descriptionTerms).subtracting(covered)
    }

    func matches(tokens: Set<String>) -> Bool {
        if !actionTerms.isDisjoint(with: tokens) {
            return true
        }
        let weakMatches = weakTerms.intersection(tokens)
        return weakMatches.count >= 2
    }
}

// MARK: - Conversation context for tool matching

/// Extracts searchable tokens and recently-used tool names from recent conversation turns.
/// Includes user text, assistant text/thinking, and explicit tool-call/tool-result metadata.
private struct ToolMatchContext {
    let latestUserText: String
    let rawText: String
    let tokens: Set<String>
    let recentToolNames: Set<String>

    var isEmpty: Bool {
        latestUserText.isEmpty && rawText.isEmpty && tokens.isEmpty && recentToolNames.isEmpty
    }

    init(messages: [Message]) {
        latestUserText = messages.last(where: { $0.role == .user })?.contentText.lowercased() ?? ""

        var rawTextParts: [String] = []
        var allTokens: Set<String> = []
        var toolNames: Set<String> = []

        // Consider the last several turns so tools stay available during multi-turn reasoning
        // and so the assistant's own planning/thinking can surface new MCP tools.
        let recentMessages = messages.suffix(8)

        for message in recentMessages {
            // Text from user/assistant messages (thinking deltas are stored as text content).
            let loweredText = message.contentText.lowercased()
            rawTextParts.append(loweredText)
            allTokens.formUnion(loweredText.toolMatchTokens())

            // Explicit tool-call names from assistant messages.
            for block in message.content {
                if case let .toolCall(toolCall) = block {
                    let name = toolCall.name.lowercased()
                    toolNames.insert(name)
                    rawTextParts.append(name)
                    allTokens.formUnion(name.toolMatchTokens())
                }
            }

            // Tool-result messages know which tool produced them.
            if let toolName = message.toolName?.lowercased() {
                toolNames.insert(toolName)
                rawTextParts.append(toolName)
                allTokens.formUnion(toolName.toolMatchTokens())
            }
        }

        rawText = rawTextParts.joined(separator: "\n")
        tokens = allTokens
        recentToolNames = toolNames
    }
}

private extension String {
    var isToolInventoryRequest: Bool {
        let text = self
        return text.contains("tools available")
            || text.contains("available tools")
            || text.contains("what tools")
            || text.contains("which tools")
            || text.contains("what mcp")
            || text.contains("list tools")
            || text.contains("list mcp")
    }

    func toolMatchTokens(minLength: Int = 3) -> Set<String> {
        Set(lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count >= minLength })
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
