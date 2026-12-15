import Foundation

public enum MCPServerHealthState: Sendable, Equatable {
    case unknown
    case healthy
    case unhealthy
}

@MainActor
@Observable
public final class AppState {
    public var sessionService = SessionService()
    public var providerService: ProviderService
    public var providerBaseURL: String = "http://127.0.0.1:5801"
    public var modelName: String = ""
    public var temperature: Double = 0.7
    public var maxTokens: Int = 8192
    public var requestTimeout: Double = 120.0
    public var projectFolderURL: URL?
    public let modelPreferences = ModelPreferences()
    public var mcpService = MCPService()
    public var subAgentDefinitions: [SubAgentDefinition] = []
    /// True when a project folder is attached but not trusted, so its
    /// `AGENTS.md` is deliberately not parsed.
    public var projectInstructionsBlocked = false
    let subAgentConcurrencyLimiter = SubAgentConcurrencyLimiter(max: 3)
    public var cachedModelCatalogs: [String: ModelCatalog] = [:]
    let defaultSystemPrompt = "You are a helpful assistant."
    let defaults: UserDefaults
    public let persistenceIO = PersistenceIO()
    /// Directory sessions persist to. Nil uses the default Application
    /// Support location; tests inject an isolated directory so parallel
    /// suites never touch the real store.
    public let sessionDirectory: URL?

    public init(
        credentialStore: any ProviderCredentialStore = KeychainProviderCredentialStore(),
        defaults: UserDefaults = .standard,
        sessionDirectory: URL? = nil,
        autoRefreshMCP: Bool = true
    ) {
        providerService = ProviderService(credentialStore: credentialStore)
        self.defaults = defaults
        self.sessionDirectory = sessionDirectory
        setupSessionServiceFactory()
        mcpService.onToolsChanged = { [weak self] in
            self?.sessionService.rebuildAllViewModelsForToolChange()
        }
        loadSettings()
        if ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] == "1" {
            configureForUITests()
        }
        let lastModel = defaults.string(forKey: "lastSelectedModel")
        if sessionService.sessions.isEmpty {
            let defaultSession = AgentSession(title: "Default")
            defaultSession.selectedProviderID = providerService.defaultProviderIDForNewSession()
            if let model = lastModel {
                defaultSession.selectedModel = model
            }
            sessionService.sessions = [defaultSession]
            sessionService.selectedSession = defaultSession
        } else {
            sessionService.selectedSession = sessionService.sessions.first
            if
                let session = sessionService.selectedSession,
                session.selectedModel.isEmpty,
                let model = lastModel
            {
                session.selectedModel = model
            }
        }
        providerService.normalizeProviderSelection(providerBaseURL: providerBaseURL)
        for session in sessionService.sessions where session.selectedProviderID.isEmpty {
            session.selectedProviderID = providerService.defaultProviderIDForNewSession()
        }
        if autoRefreshMCP, ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] != "1" {
            Task { await mcpService.refreshMCPTools() }
            Task { await refreshModelCatalogs() }
        }
    }

    public func makeAgentViewModel(for modelID: String) -> AgentViewModel {
        let session = AgentSession(title: "Factory")
        session.selectedProviderID = defaultProviderIDForNewSession()
        return makeAgentViewModel(for: modelID, session: session)
    }

    public func agentViewModel(for session: AgentSession) -> AgentViewModel {
        sessionService.agentViewModel(for: session)
    }

    public func makeAgentViewModel(for session: AgentSession) -> AgentViewModel {
        let modelID = resolvedModelID(for: session)
        let viewModel = makeAgentViewModel(for: modelID, session: session)
        viewModel.restoreSession(
            id: session.id,
            messages: session.messages.map { Message(from: $0) },
            context: session.contextMessages?.map { Message(from: $0) },
            learnedContextWindow: session.learnedContextWindow
        )
        return viewModel
    }

    public func makeAgentViewModel(for modelID: String, session: AgentSession) -> AgentViewModel {
        let profileID = resolvedProviderProfile(for: session)?.id ?? session.selectedProviderID
        let parentConfig = makeParentConfig(for: modelID, session: session, profileID: profileID)
        let tools = makeTools(for: modelID, session: session, parentConfig: parentConfig)
        let provider = makeAgentProvider(for: modelID, session: session)
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: tools),
            config: parentConfig,
            initialMessages: session.messages.map { Message(from: $0) }
        )
        let viewModel = AgentViewModel(
            agent: agent,
            systemPrompt: session.systemPrompt.isEmpty ? defaultSystemPrompt : session.systemPrompt,
            temperature: session.temperature,
            maxTokens: session.maxTokens,
            providerProfileID: profileID
        )
        configure(viewModel, profileID: profileID)
        return viewModel
    }
}

private extension AppState {
    func makeParentConfig(
        for modelID: String,
        session: AgentSession,
        profileID: String
    ) -> AgentConfig {
        let resolvedWindow = resolvedContextWindow(for: modelID, profileID: profileID)
        let scaffolding = ModelScaffolding.detect(for: modelID)
        return AgentConfig(
            systemPrompt: session.systemPrompt.isEmpty ? defaultSystemPrompt : session.systemPrompt,
            temperature: session.temperature,
            maxTokens: session.maxTokens,
            compactionEnabled: true,
            contextWindow: resolvedWindow,
            maxMCPSchemasPerRequest: scaffolding.mcpSchemaCap ?? 8
        )
    }

    func makeTools(
        for modelID: String,
        session: AgentSession,
        parentConfig: AgentConfig
    ) -> [any Tool] {
        let workdir = projectFolderURL?.path
        let mcpTools = mcpService.mcpActiveTools
        var tools = builtInTools(workingDirectory: workdir) + mcpTools
        if !mcpTools.isEmpty {
            tools.append(MCPListTool(tools: mcpTools))
        }
        agentLog
            .debug(
                "makeAgentViewModel for \(modelID): including \(mcpTools.count) MCP tools: \(mcpTools.map(\.definition.name).joined(separator: ", "))"
            )
        if !subAgentDefinitions.isEmpty {
            tools.append(
                makeSubAgentTool(
                    modelID: modelID,
                    session: session,
                    parentConfig: parentConfig,
                    existingTools: tools
                )
            )
        }
        return tools
    }

    func builtInTools(workingDirectory: String?) -> [any Tool] {
        [
            ReadTool(workingDirectory: workingDirectory),
            GrepTool(workingDirectory: workingDirectory),
            WriteTool(workingDirectory: workingDirectory),
            EditTool(workingDirectory: workingDirectory),
            ShellTool(workingDirectory: workingDirectory)
        ]
    }

    func makeSubAgentTool(
        modelID: String,
        session: AgentSession,
        parentConfig: AgentConfig,
        existingTools: [any Tool]
    ) -> SubAgentTool {
        let fallbackURL = PiChatDefaults.localBaseURL
        return SubAgentTool(
            definitions: subAgentDefinitions,
            providerFactory: { @MainActor @Sendable [weak self, modelID, session] in
                guard let self else {
                    return OpenAIProvider(
                        name: "fallback",
                        modelID: modelID, baseURL: fallbackURL, authToken: nil
                    )
                }
                return makeAgentProvider(for: modelID, session: session)
            },
            allTools: ToolRegistry(tools: existingTools),
            limiter: subAgentConcurrencyLimiter,
            parentConfig: parentConfig
        )
    }

    func configure(_ viewModel: AgentViewModel, profileID: String) {
        viewModel.compactionEnabled = true
        viewModel.resolveContextWindow = { [weak self] modelID in
            self?.resolvedContextWindow(for: modelID, profileID: profileID) ?? 32768
        }
        viewModel.projectPath = projectFolderURL?.path
        _ = viewModel.configuredForLifecycle(in: self)
    }
}

private extension AgentViewModel {
    func configuredForLifecycle(in appState: AppState) -> AgentViewModel {
        onStreamingComplete = { [weak appState] vm in
            guard let appState else { return }
            if let session = appState.sessionService.sessions.first(where: { $0.id == vm.sessionID }) {
                appState.syncSession(session, from: vm)
                appState.sessionService.rebuildViewModel(for: session, ifNotStreaming: true)
            }
            appState.sessionService.evictFinishedViewModel(for: vm.sessionID)
        }
        onIntermediateSave = { [weak appState] vm in
            guard let appState else { return }
            if let session = appState.sessionService.sessions.first(where: { $0.id == vm.sessionID }) {
                appState.syncSession(session, from: vm)
            }
        }
        return self
    }
}
