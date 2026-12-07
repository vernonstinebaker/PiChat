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
    private let defaultSystemPrompt = "You are a helpful assistant."
    private let defaults: UserDefaults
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

    public func refreshModelCatalogs() async {
        for profile in providerService.providerProfiles {
            let token = providerService.authToken(for: profile.id)
            do {
                let catalog = try await ModelCatalogService().fetchCatalog(for: profile, authToken: token)
                cachedModelCatalogs[profile.id] = catalog
            } catch {
                agentLog.error("Catalog refresh failed for \(profile.id): \(error.localizedDescription)")
            }
        }
    }

    public func modelCount(for providerID: String) -> Int {
        guard let catalog = cachedModelCatalogs[providerID] else { return 0 }
        return catalog.local.count + catalog.remote.count
    }

    private func setupSessionServiceFactory() {
        sessionService.makeViewModel = { @MainActor [weak self] session in
            guard let self else {
                let provider = UITestProvider(modelID: session.selectedModel)
                let agent = Agent(
                    provider: provider,
                    tools: ToolRegistry(tools: []),
                    config: AgentConfig(systemPrompt: "", temperature: 0.7, maxTokens: 8192)
                )
                return AgentViewModel(agent: agent, systemPrompt: "", temperature: 0.7, maxTokens: 8192)
            }
            return makeAgentViewModel(for: resolvedModelID(for: session), session: session)
        }
    }

    public func makeAgentProvider(for modelID: String, session: AgentSession? = nil) -> any Provider {
        providerService.makeProvider(
            for: modelID,
            session: session,
            providerBaseURL: providerBaseURL,
            requestTimeout: requestTimeout
        )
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
        let workdir = projectFolderURL?.path
        let mcpTools = mcpService.mcpActiveTools
        var tools: [any Tool] = [
            ReadTool(workingDirectory: workdir),
            GrepTool(workingDirectory: workdir),
            WriteTool(workingDirectory: workdir),
            EditTool(workingDirectory: workdir),
            ShellTool(workingDirectory: workdir)
        ] + mcpTools
        if !mcpTools.isEmpty {
            tools.append(MCPListTool(tools: mcpTools))
        }
        agentLog
            .debug(
                "makeAgentViewModel for \(modelID): including \(mcpTools.count) MCP tools: \(mcpTools.map(\.definition.name).joined(separator: ", "))"
            )

        let provider = makeAgentProvider(for: modelID, session: session)
        let profileID = resolvedProviderProfile(for: session)?.id ?? session.selectedProviderID
        let resolvedWindow = resolvedContextWindow(for: modelID, profileID: profileID)
        let scaffolding = ModelScaffolding.detect(for: modelID)
        let parentConfig = AgentConfig(
            systemPrompt: session.systemPrompt.isEmpty ? defaultSystemPrompt : session.systemPrompt,
            temperature: session.temperature,
            maxTokens: session.maxTokens,
            compactionEnabled: true,
            contextWindow: resolvedWindow,
            maxMCPSchemasPerRequest: scaffolding.mcpSchemaCap ?? 8
        )
        if !subAgentDefinitions.isEmpty {
            let fallbackURL = PiChatDefaults.localBaseURL
            let subAgentTool = SubAgentTool(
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
                allTools: ToolRegistry(tools: tools),
                limiter: subAgentConcurrencyLimiter,
                parentConfig: parentConfig
            )
            tools.append(subAgentTool)
        }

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
        viewModel.compactionEnabled = true
        viewModel.resolveContextWindow = { [weak self] modelID in
            self?.resolvedContextWindow(for: modelID, profileID: profileID) ?? 32768
        }
        viewModel.projectPath = projectFolderURL?.path
        return viewModel.configuredForLifecycle(in: self)
    }

    public var isProjectTrusted: Bool {
        guard let projectFolderURL else { return false }
        return ProjectTrust.isTrusted(projectFolderURL, in: AppSettings.trustedProjectPaths(in: defaults))
    }

    public func setProjectTrust(_ trusted: Bool) {
        guard let projectFolderURL else { return }
        let canonical = ProjectTrust.canonicalPath(for: projectFolderURL)
        var paths = AppSettings.trustedProjectPaths(in: defaults)
        if trusted {
            guard !ProjectTrust.isTrusted(projectFolderURL, in: paths) else { return }
            paths.append(canonical)
        } else {
            let remaining = paths.filter {
                ProjectTrust.canonicalPath(for: URL(fileURLWithPath: $0)) != canonical
            }
            guard remaining.count != paths.count else { return }
            paths = remaining
        }
        AppSettings.setTrustedProjectPaths(paths, in: defaults)
        saveSettings()
        reloadSubAgentDefinitions()
        sessionService.rebuildAllViewModelsForToolChange()
    }

    public func reloadSubAgentDefinitions() {
        guard let projectURL = projectFolderURL else {
            subAgentDefinitions = []
            projectInstructionsBlocked = false
            return
        }
        guard isProjectTrusted else {
            subAgentDefinitions = []
            projectInstructionsBlocked = true
            return
        }
        projectInstructionsBlocked = false
        let agentsURL = projectURL.appendingPathComponent("AGENTS.md")
        if
            let data = try? Data(contentsOf: agentsURL),
            let markdown = String(data: data, encoding: .utf8)
        {
            subAgentDefinitions = SubAgentLoader.parse(markdown)
        } else {
            subAgentDefinitions = []
        }
    }

    public func authToken(for providerID: String) -> String? {
        providerService.authToken(for: providerID)
    }

    public func cachedAuthToken(for providerID: String) -> String? {
        providerService.cachedAuthToken(for: providerID)
    }

    public func setAuthToken(_ token: String?, for providerID: String) {
        providerService.setAuthToken(token, for: providerID)
    }

    public func saveProviderProfile(_ profile: ProviderProfile, authToken: String?, catalog: ModelCatalog? = nil) {
        providerService.saveProviderProfile(profile, authToken: authToken)
        if let catalog {
            cachedModelCatalogs[profile.id] = catalog
        }
        providerBaseURL = providerService.currentProviderProfile()?.baseURL ?? providerBaseURL
        saveSettings()
    }

    @discardableResult
    public func deleteProviderProfile(_ providerID: String) -> Bool {
        let oldProfiles = providerService.providerProfiles
        providerService.deleteProviderProfile(providerID)
        guard oldProfiles.count != providerService.providerProfiles.count else { return false }

        let fallbackProviderID = providerService.providerProfiles[0].id
        for session in sessionService.sessions where session.selectedProviderID == providerID {
            selectProviderProfile(fallbackProviderID, for: session)
        }

        // Sessions with an empty selectedProviderID inherited the deleted
        // profile via app-level selection; their cached view models still
        // target the dead provider and must be rebuilt onto the fallback.
        sessionService.rebuildAllViewModelsForToolChange()

        providerBaseURL = providerService.currentProviderProfile()?.baseURL ?? providerBaseURL
        saveSettings()
        return true
    }

    public func moveProviderProfile(from source: IndexSet, to destination: Int) {
        providerService.moveProviderProfile(from: source, to: destination)
        saveSettings()
    }

    public func saveMCPServer(_ server: MCPServer) {
        mcpService.saveMCPServer(server)
        saveSettings()
    }

    public func deleteMCPServer(_ id: String) {
        mcpService.deleteMCPServer(id)
        saveSettings()
    }

    public func currentProviderProfile() -> ProviderProfile? {
        providerService.currentProviderProfile()
    }

    public func resolvedProviderProfile(for session: AgentSession?) -> ProviderProfile? {
        providerService.resolvedProviderProfile(for: session)
    }

    public func defaultProviderIDForNewSession() -> String {
        providerService.defaultProviderIDForNewSession()
    }

    public func resolvedContextWindow(for modelID: String, profileID: String? = nil) -> Int {
        if let profileID, let catalog = cachedModelCatalogs[profileID] {
            return catalog.resolvedContextWindow(for: modelID)
        }
        for catalog in cachedModelCatalogs.values where catalog.contextLengths[modelID] != nil {
            return catalog.resolvedContextWindow(for: modelID)
        }
        return ModelCatalog().resolvedContextWindow(for: modelID)
    }

    public func preferredModelID(for catalog: ModelCatalog, currentModelID: String) -> String? {
        let allModels = catalog.local + catalog.remote
        guard !allModels.isEmpty else { return nil }

        if !currentModelID.isEmpty, allModels.contains(currentModelID) {
            return currentModelID
        }

        return allModels.first(where: { modelPreferences.isFavorite($0) })
            ?? catalog.local.first
            ?? catalog.remote.first
    }

    public func selectProviderProfile(_ providerID: String, for session: AgentSession) {
        guard providerService.providerProfiles.contains(where: { $0.id == providerID }) else { return }
        session.selectedProviderID = providerID
        providerService.selectProviderProfile(providerID)

        rebuildAgentViewModel(for: session, ifNotStreaming: true)

        saveSession(session)
    }
}

// MARK: - Session Lifecycle

public extension AppState {
    func newSession() {
        let currentSession = sessionService.selectedSession
        let providerID: String
        if
            let currentProviderID = currentSession?.selectedProviderID,
            providerService.providerProfiles.contains(where: { $0.id == currentProviderID })
        {
            providerID = currentProviderID
            providerService.selectProviderProfile(currentProviderID)
        } else {
            providerID = providerService.defaultProviderIDForNewSession()
        }
        let modelID = currentSession.map(resolvedModelID(for:))
            ?? defaults.string(forKey: "lastSelectedModel")
            ?? ""

        autoTitleIfNeeded()
        let session = sessionService.newSession(defaultProviderID: providerID, defaultModelID: modelID)
        saveSession(session)
    }

    func deleteSession(at index: Int) {
        guard sessionService.sessions.indices.contains(index) else { return }
        let removed = sessionService.sessions[index]
        SessionStore.delete(removed.id, directory: sessionDirectory)
        sessionService.deleteSession(removed)
    }

    func deleteSessions(at indices: IndexSet) {
        for index in indices.sorted(by: >) {
            deleteSession(at: index)
        }
    }

    func renameSession(_ session: AgentSession, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        session.title = trimmed
        saveSession(session)
    }

    func saveCurrentSession() {
        guard let session = sessionService.selectedSession else { return }
        saveSession(session)
    }

    func autoTitleIfNeeded() {
        guard let session = sessionService.selectedSession else { return }
        guard session.title == "New Session" || session.title == "Default" else { return }
        let userMessages = session.messages.filter { $0.role == "user" }
        guard userMessages.count >= 1 else { return }

        let content = userMessages.prefix(3).map(\.content).joined(separator: " ")
        let prompt =
            "Summarize this conversation into a 3-5 word title. Reply with ONLY the title, no quotes or punctuation.\n\n\(content)"

        let provider = makeAgentProvider(for: session.selectedModel, session: session)
        let message = Message(role: .user, content: [.text(TextContent(text: prompt))])

        Task {
            var title = ""
            do {
                for try await event in provider.stream(
                    model: session.selectedModel,
                    messages: [message],
                    tools: [],
                    options: StreamOptions(temperature: 0.3, maxTokens: 20)
                ) {
                    if case let .textDelta(text) = event {
                        title += text
                    }
                }
            } catch {
                return
            }
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard !trimmed.isEmpty, trimmed.count < 80 else { return }
            session.title = trimmed
            saveSession(session)
        }
    }

    func exportSession(_ session: AgentSession) async -> URL? {
        let data = session.snapshot()
        guard let json = try? JSONEncoder().encode(data) else { return nil }
        let url = await persistenceIO.temporaryDirectory
            .appendingPathComponent(
                "\(session.title.replacingOccurrences(of: " ", with: "_"))_\(Date().timeIntervalSince1970).pichat"
            )
        try? await persistenceIO.writeData(json, to: url)
        return url
    }

    func importSession(from url: URL) async -> AgentSession? {
        guard
            let data = try? await persistenceIO.readData(from: url),
            let sessionData = try? JSONDecoder().decode(SessionData.self, from: data) else { return nil }
        let session = AgentSession(id: UUID(), title: sessionData.title)
        session.restore(from: sessionData)
        sessionService.sessions.append(session)
        saveSession(session)
        return session
    }
}

// MARK: - Session Management

public extension AppState {
    func syncSession(_ session: AgentSession, from viewModel: AgentViewModel) {
        session.selectedModel = viewModel.modelID
        session.selectedProviderID = viewModel.providerProfileID
        if !viewModel.providerProfileID.isEmpty {
            providerService.selectedProviderProfileID = viewModel.providerProfileID
            providerService.lastUsedProviderProfileID = viewModel.providerProfileID
        }
        session.temperature = viewModel.temperature
        session.maxTokens = viewModel.maxTokens
        session.systemPrompt = viewModel.systemPrompt
        session.learnedContextWindow = viewModel.learnedContextWindow
        session.messages = viewModel.messages.map(ChatMessage.init)
        session.contextMessages = viewModel.contextSnapshot.map(ChatMessage.init)
        if
            let firstUserMessage = session.messages.first(where: { $0.role == "user" }),
            session.title == "New Session" || session.title == "Default"
        {
            session.title = String(firstUserMessage.content.prefix(40)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        saveSession(session)
    }

    func resolvedModelID(for session: AgentSession) -> String {
        if !session.selectedModel.isEmpty {
            return session.selectedModel
        }
        if !modelName.isEmpty {
            return modelName
        }
        let lastModel = defaults.string(forKey: "lastSelectedModel") ?? ""
        if !lastModel.isEmpty {
            session.selectedModel = lastModel
        }
        return lastModel
    }

    var hasModelName: Bool {
        let stored = modelName
        if !stored.isEmpty {
            return true
        }
        if let last = defaults.string(forKey: "lastSelectedModel"), !last.isEmpty {
            modelName = last
            return true
        }
        return false
    }

    func isSessionStreaming(_ session: AgentSession) -> Bool {
        sessionService.isSessionStreaming(session)
    }

    func evictFinishedViewModel(for sessionID: UUID) {
        sessionService.evictFinishedViewModel(for: sessionID)
    }

    func selectModel(
        _ modelID: String,
        providerID: String? = nil,
        for session: AgentSession? = nil
    ) {
        let session = session ?? sessionService.selectedSession
        if let session, sessionService.isSessionStreaming(session) {
            return
        }
        modelName = modelID
        defaults.set(modelID, forKey: "lastSelectedModel")

        guard let session else { return }

        session.selectedModel = modelID
        if
            let providerID,
            providerService.providerProfiles.contains(where: { $0.id == providerID })
        {
            session.selectedProviderID = providerID
            providerService.selectProviderProfile(providerID)
        }

        sessionService.rebuildViewModel(for: session, ifNotStreaming: true)
        saveSession(session)
    }
}

// MARK: - Session Persistence

extension AppState {
    public func saveSettings() {
        if let encodedProfiles = try? JSONEncoder().encode(providerService.providerProfiles) {
            defaults.set(encodedProfiles, forKey: "providerProfiles")
        }
        if let data = try? JSONEncoder().encode(mcpService.mcpServers) {
            defaults.set(data, forKey: "mcpServers")
        }
        defaults.set(providerService.selectedProviderProfileID, forKey: "selectedProviderProfileID")
        defaults.set(providerService.lastUsedProviderProfileID, forKey: "lastUsedProviderProfileID")
        defaults.set(providerBaseURL, forKey: "providerBaseURL")
        defaults.set(modelName, forKey: "modelName")
        defaults.set(temperature, forKey: "temperature")
        defaults.set(maxTokens, forKey: "maxTokens")
        defaults.set(requestTimeout, forKey: "requestTimeout")
        defaults.set(projectFolderURL?.path, forKey: "projectFolderPath")
    }

    func loadSettings() {
        providerBaseURL = defaults.string(forKey: "providerBaseURL") ?? "http://127.0.0.1:5801"
        if
            let data = defaults.data(forKey: "providerProfiles"),
            let decoded = try? JSONDecoder().decode([ProviderProfile].self, from: data),
            !decoded.isEmpty
        {
            providerService.providerProfiles = decoded
        } else {
            providerService.providerProfiles = [ProviderProfile.defaultLocal(baseURL: providerBaseURL)]
        }
        providerService.selectedProviderProfileID = defaults.string(forKey: "selectedProviderProfileID")
            ?? providerService.providerProfiles.first?.id ?? ""
        providerService.lastUsedProviderProfileID = defaults.string(forKey: "lastUsedProviderProfileID")
            ?? providerService.selectedProviderProfileID
        modelName = defaults.string(forKey: "modelName") ?? ""
        temperature = defaults.double(forKey: "temperature")
        if temperature == 0 {
            temperature = 0.7
        }
        maxTokens = defaults.integer(forKey: "maxTokens")
        if maxTokens == 0 {
            maxTokens = 8192
        }
        requestTimeout = defaults.double(forKey: "requestTimeout")
        if requestTimeout == 0 {
            let baseURL = URL(string: providerBaseURL) ?? PiChatDefaults.localBaseURL
            requestTimeout = resolveProviderRequestTimeout(baseURL: baseURL)
        }
        if
            let projectFolderPath = defaults.string(forKey: "projectFolderPath"),
            !projectFolderPath.isEmpty
        {
            projectFolderURL = URL(fileURLWithPath: projectFolderPath)
        }
        reloadSubAgentDefinitions()
        loadSessions()
        providerService.normalizeProviderSelection(providerBaseURL: providerBaseURL)
        if
            let data = defaults.data(forKey: "mcpServers"),
            let decoded = try? JSONDecoder().decode([MCPServer].self, from: data)
        {
            mcpService.mcpServers = decoded
        }
    }

    func saveSession(_ session: AgentSession) {
        session.updatedAt = Date()
        let data = session.snapshot()
        do {
            try SessionStore.saveSync(data, directory: sessionDirectory)
        } catch {
            agentLog.error("Session save failed: \(error.localizedDescription)")
        }
    }

    func loadSessions() {
        var loaded: [AgentSession] = []
        for manifest in SessionStore.listSessions(directory: sessionDirectory) {
            if let sessionData = SessionStore.load(manifest.id, directory: sessionDirectory) {
                let session = AgentSession(id: manifest.id, title: sessionData.title)
                session.restore(from: sessionData)
                loaded.append(session)
            } else {
                agentLog.error("Quarantining unreadable session file \(manifest.fileURL.lastPathComponent)")
                SessionStore.quarantineCorrupt(url: manifest.fileURL, directory: sessionDirectory)
            }
        }
        sessionService.sessions = loaded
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

extension Message {
    init(from chatMessage: ChatMessage) {
        let role = MessageRole(rawValue: chatMessage.role) ?? .assistant
        var content: [MessageContent] = []
        if let reasoning = chatMessage.reasoningContent, !reasoning.isEmpty {
            content.append(.thinking(ThinkingContent(thinking: reasoning)))
        }
        if !chatMessage.content.isEmpty {
            content.append(.text(TextContent(text: chatMessage.content)))
        }
        if let toolCalls = chatMessage.toolCalls {
            content.append(contentsOf: toolCalls.map { .toolCall(ToolCallBlock(
                id: $0.id,
                name: $0.name,
                arguments: $0.argumentsJSON.asJSONObject
            )) }.filter(\.hasValidToolCall))
        }
        if let images = chatMessage.images {
            content.append(contentsOf: images.map { .image(ImageContent(
                data: $0.data.base64EncodedString(),
                mimeType: $0.mimeType
            )) })
        }
        if content.isEmpty {
            content = [.text(TextContent(text: ""))]
        }
        self.init(
            id: chatMessage.id,
            role: role,
            content: content,
            toolCallID: chatMessage.toolCallId,
            toolName: chatMessage.toolName
        )
    }
}

private extension ChatMessage {
    init(_ message: Message) {
        var text = ""
        var reasoning: String?
        var toolCalls: [ToolCall] = []
        var images: [ImageAttachment] = []

        for block in message.content {
            switch block {
            case let .text(content):
                text += content.text
            case let .thinking(content):
                reasoning = content.thinking
            case let .toolCall(call):
                guard call.isValidForPersistence else { continue }
                let data = try? JSONEncoder().encode(call.arguments)
                let argumentsJSON = data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                toolCalls.append(ToolCall(id: call.id, name: call.name, argumentsJSON: argumentsJSON))
            case let .image(content):
                let format = content.mimeType.replacingOccurrences(of: "image/", with: "")
                if let data = Data(base64Encoded: content.data) {
                    images.append(ImageAttachment(data: data, format: format))
                }
            }
        }

        self.init(
            id: message.id,
            role: message.role.rawValue,
            content: text,
            reasoningContent: reasoning,
            toolCalls: toolCalls.isEmpty ? nil : toolCalls,
            toolCallId: message.toolCallID,
            toolName: message.toolName,
            images: images.isEmpty ? nil : images
        )
    }
}

private extension MessageContent {
    var hasValidToolCall: Bool {
        guard case let .toolCall(call) = self else { return true }
        return call.isValidForPersistence
    }
}

private extension ToolCallBlock {
    var isValidForPersistence: Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

private extension String {
    var asJSONObject: [String: JSONValue] {
        guard
            let data = data(using: .utf8),
            let object = try? JSONDecoder().decode([String: JSONValue].self, from: data) else
        {
            return [:]
        }
        return object
    }
}
