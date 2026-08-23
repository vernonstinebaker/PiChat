import Foundation

// MARK: - Keyword index

/// An ephemeral, Foundation-only inverted index for MCP tool selection.
///
/// The index is rebuilt whenever the agent's tool set changes, so it always reflects
/// the currently registered MCP servers without any persistent state or external dependencies.
struct MCPToolKeywordIndex {
    private let entries: [Entry]

    private struct Entry {
        let definition: ToolDefinition
        let keywords: MCPToolKeywords
    }

    init(tools: [ToolDefinition]) {
        entries = tools.map { Entry(definition: $0, keywords: MCPToolKeywords(definition: $0)) }
    }

    /// Returns the names of tools whose metadata matches the current conversation context.
    /// Does not include recently-invoked tools or inventory overrides — those are handled
    /// by the caller. Prefix hits are candidates, not a request-level insert-all.
    func matchingToolNames(for context: ToolMatchContext) -> Set<String> {
        Set(rankedCandidates(for: context).map(\.name))
    }

    func exactNameMentions(in context: ToolMatchContext) -> Set<String> {
        Set(
            entries
                .filter { context.rawText.contains($0.definition.name.lowercased()) }
                .map { $0.definition.name.lowercased() }
        )
    }

    func rankedCandidates(for context: ToolMatchContext) -> [MCPToolCandidate] {
        let exactNames = exactNameMentions(in: context)
        let suppressedPrefixes = Set(
            entries
                .filter { exactNames.contains($0.definition.name.lowercased()) }
                .compactMap(\.keywords.serverPrefix)
        )

        var candidates: [MCPToolCandidate] = []
        for entry in entries {
            let name = entry.definition.name.lowercased()
            let keywords = entry.keywords
            if exactNames.contains(name) {
                candidates.append(MCPToolCandidate(name: name, rank: 0))
                continue
            }
            if keywords.matchesStrong(tokens: context.tokens) {
                candidates.append(MCPToolCandidate(name: name, rank: 1))
                continue
            }
            if
                let prefix = keywords.serverPrefix,
                !suppressedPrefixes.contains(prefix),
                context.rawText.contains(prefix)
            {
                candidates.append(MCPToolCandidate(name: name, rank: 2))
                continue
            }
            if keywords.matchesWeak(tokens: context.tokens) {
                candidates.append(MCPToolCandidate(name: name, rank: 3))
            }
        }

        let sorted = candidates.sorted { lhs, rhs in
            if lhs.rank != rhs.rank {
                return lhs.rank < rhs.rank
            }
            return lhs.name < rhs.name
        }
        agentLog.debug(
            "MCPToolKeywordIndex: context tokens=\(context.tokens.sorted()); matched \(sorted.map(\.name).joined(separator: ", "))"
        )
        return sorted
    }
}

struct MCPToolCandidate: Equatable {
    let name: String
    let rank: Int
}

// MARK: - Per-tool keywords

/// Searchable keywords derived dynamically from a single MCP tool's metadata.
/// No fixed stop-word list — relevance comes from the tool's own name, description,
/// and input schema.
struct MCPToolKeywords {
    /// The server/category prefix before `__`, if any (e.g. "docs" in "docs__search").
    let serverPrefix: String?
    /// High-signal terms from the action part of the name (e.g. "search", "create", "task")
    /// and from parameter property names.
    let strongTerms: Set<String>
    /// Lower-signal terms from the description and parameter descriptions;
    /// require multiple matches.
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

        let (parameterNames, parameterDescriptions) = Self.parameterTerms(from: definition.inputSchema)

        strongTerms = Set(actionParts).union(parameterNames)

        // Tokens from the tool description and parameter descriptions, excluding terms
        // already covered by the name or parameter names.
        let descriptionTerms = definition.description.lowercased()
            .toolMatchTokens()
        let covered = strongTerms.union(serverPrefix.map { [$0] } ?? [])
        weakTerms = descriptionTerms
            .union(parameterDescriptions)
            .subtracting(covered)
    }

    func matches(tokens: Set<String>) -> Bool {
        matchesStrong(tokens: tokens) || matchesWeak(tokens: tokens)
    }

    func matchesStrong(tokens: Set<String>) -> Bool {
        !strongTerms.isDisjoint(with: tokens)
    }

    func matchesWeak(tokens: Set<String>) -> Bool {
        weakTerms.intersection(tokens).count >= 2
    }

    // MARK: - Parameter extraction

    private static func parameterTerms(
        from inputSchema: [String: JSONValue]
    ) -> (names: Set<String>, descriptionTerms: Set<String>) {
        var names: Set<String> = []
        var descriptionTerms: Set<String> = []

        guard case let .object(properties) = inputSchema["properties"] else {
            return (names, descriptionTerms)
        }

        for (propertyName, propertyValue) in properties {
            names.formUnion(propertyName.lowercased().toolMatchTokens(minLength: 1))

            guard case let .object(propertyDict) = propertyValue else { continue }

            if case let .string(description) = propertyDict["description"] {
                descriptionTerms.formUnion(description.lowercased().toolMatchTokens())
            }
        }

        if case let .array(required) = inputSchema["required"] {
            for item in required {
                if case let .string(name) = item {
                    names.formUnion(name.lowercased().toolMatchTokens(minLength: 1))
                }
            }
        }

        return (names, descriptionTerms)
    }
}

// MARK: - Conversation context

/// Extracts searchable tokens and recently-used tool names from recent conversation turns.
/// Includes user text, assistant text/thinking, and explicit tool-call/tool-result metadata.
struct ToolMatchContext {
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

// MARK: - String helpers

extension String {
    var isToolInventoryRequest: Bool {
        contains("tools available")
            || contains("available tools")
            || contains("what tools")
            || contains("which tools")
            || contains("what mcp")
            || contains("list tools")
            || contains("list mcp")
    }

    func toolMatchTokens(minLength: Int = 3) -> Set<String> {
        Set(lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count >= minLength })
    }
}
