import Foundation

// MARK: - Concurrency Limiter

public actor SubAgentConcurrencyLimiter {
    private var available: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(max: Int) {
        available = max
    }

    public func acquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { c in
            waiters.append(c)
        }
    }

    public func release() {
        if waiters.isEmpty {
            available += 1
        } else {
            let waiter = waiters.removeFirst()
            waiter.resume()
        }
    }
}

// MARK: - Sub-Agent Tool

public struct SubAgentTool: Tool {
    public let definition: ToolDefinition

    private let definitions: [String: SubAgentDefinition]
    private let providerFactory: @Sendable () async -> any Provider
    private let allTools: ToolRegistry
    private let limiter: SubAgentConcurrencyLimiter
    private let parentConfig: AgentConfig

    public init(
        definitions: [SubAgentDefinition],
        providerFactory: @escaping @Sendable () async -> any Provider,
        allTools: ToolRegistry,
        limiter: SubAgentConcurrencyLimiter,
        parentConfig: AgentConfig = AgentConfig()
    ) {
        let defs = Dictionary(uniqueKeysWithValues: definitions.map { ($0.name, $0) })
        self.definitions = defs
        self.providerFactory = providerFactory
        self.allTools = allTools
        self.limiter = limiter
        self.parentConfig = parentConfig

        let agentList = defs.keys.sorted().joined(separator: ", ")
        let agentNameSchema: [String: JSONValue] = [
            "type": "string",
            "description": .string("Name of the sub-agent. Available: \(agentList).")
        ]
        let taskSchema: [String: JSONValue] = [
            "type": "string",
            "description": "The task for the sub-agent."
        ]
        definition = ToolDefinition(
            name: "delegate_to_agent",
            description: "Delegate a task to a named sub-agent. "
                + "The sub-agent works autonomously and returns its response. "
                + "Available agents: \(agentList). "
                + "Use this when a task can be performed independently "
                + "and in parallel with other work.",
            inputSchema: [
                "type": "object",
                "properties": [
                    "agentName": .object(agentNameSchema),
                    "task": .object(taskSchema)
                ],
                "required": ["agentName", "task"]
            ]
        )
    }

    public func execute(_ call: ToolCall) async throws -> String {
        let (agentName, task): (String, String) = try parseArguments(call.argumentsJSON)

        guard let subDef = definitions[agentName] else {
            throw SubAgentError.unknownAgent(name: agentName, available: Array(definitions.keys))
        }

        await limiter.acquire()
        defer { Task { await limiter.release() } }

        let provider = await providerFactory()
        let filteredTools = resolvedTools(for: subDef)
        let subConfig = resolvedConfig(for: subDef)
        let subAgent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: filteredTools),
            config: subConfig
        )
        await subAgent.seedExposedMCPNames(subDef.tools)

        var response = ""
        var promptTokens = 0
        var cachedTokens = 0
        let taskMessage = Message(role: .user, content: [.text(TextContent(text: task))])
        for try await event in subAgent.run(messages: [taskMessage]) {
            switch event {
            case let .messageEnd(msg) where msg.role == .assistant:
                response = msg.contentText
            case let .usageUpdate(usage):
                promptTokens += usage.promptTokens
                cachedTokens += usage.cachedTokens
            case .agentStart, .agentEnd, .turnStart, .turnEnd, .messageStart, .messageUpdate, .messageEnd,
                 .toolExecutionStart, .toolProgress, .toolExecutionEnd, .error, .messagesReplaced,
                 .loopObservation, .runEnd, .contextWindowLearned:
                break
            }
        }

        if response.isEmpty {
            response = "[\(agentName) completed with no output]"
        }
        if promptTokens > 0 || cachedTokens > 0 {
            response += "\n[sub-agent usage prompt=\(promptTokens) cached=\(cachedTokens)]"
        }
        return response
    }

    func resolvedTools(for subDef: SubAgentDefinition) -> [any Tool] {
        let registered = allTools.allTools()
        if subDef.tools.isEmpty {
            return registered.filter { tool in
                let name = tool.definition.name
                return !name.contains("__")
                    && name != "mcp_list"
                    && name != "delegate_to_agent"
                    && name != "context"
            }
        }
        let allowed = Set(subDef.tools)
        return registered.filter { allowed.contains($0.definition.name) }
    }

    func resolvedConfig(for agentName: String) -> AgentConfig? {
        guard let subDef = definitions[agentName] else { return nil }
        return resolvedConfig(for: subDef)
    }

    func resolvedConfig(for subDef: SubAgentDefinition) -> AgentConfig {
        var config = AgentConfig(
            systemPrompt: subDef.systemPrompt,
            maxToolIterations: parentConfig.maxToolIterations,
            temperature: parentConfig.temperature,
            maxTokens: parentConfig.maxTokens
        )
        config.softHandoffThreshold = parentConfig.softHandoffThreshold
        config.softHandoffMinCap = parentConfig.softHandoffMinCap
        config.loopWarnThreshold = parentConfig.loopWarnThreshold
        config.loopVetoThreshold = parentConfig.loopVetoThreshold
        config.loopBreakerVetoStreak = parentConfig.loopBreakerVetoStreak
        config.compactionEnabled = parentConfig.compactionEnabled
        config.compactionTokenThreshold = parentConfig.compactionTokenThreshold
        config.contextWindow = parentConfig.contextWindow
        config.compactionTriggerFraction = parentConfig.compactionTriggerFraction
        config.streamRetryPolicy = parentConfig.streamRetryPolicy
        config.maxConcurrentTools = parentConfig.maxConcurrentTools
        config.maxMCPSchemasPerRequest = parentConfig.maxMCPSchemasPerRequest
        // Children only get the context verb when they explicitly name it.
        config.contextToolEnabled = subDef.tools.contains("context")
        return config
    }
}

// MARK: - Argument parsing

private func parseArguments(_ json: String) throws -> (agentName: String, task: String) {
    guard
        let data = json.data(using: .utf8),
        let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any],
        let agentName = dict["agentName"] as? String,
        let task = dict["task"] as? String,
        !agentName.isEmpty,
        !task.isEmpty else
    {
        throw SubAgentError.invalidArguments
    }
    return (agentName, task)
}

// MARK: - Errors

public enum SubAgentError: Error, LocalizedError, Sendable, Equatable {
    case invalidArguments
    case unknownAgent(name: String, available: [String])

    public var errorDescription: String? {
        switch self {
        case .invalidArguments:
            "SubAgentTool: missing or invalid argument"
        case let .unknownAgent(name, available):
            "SubAgentTool: unknown agent '\(name)'. Available: \(available.sorted().joined(separator: ", "))"
        }
    }
}
