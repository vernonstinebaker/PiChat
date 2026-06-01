import Foundation

public enum MCPServerHealthState: Sendable, Equatable {
    case unknown
    case healthy
    case unhealthy
}

@MainActor
@Observable
public final class AppState {
    public var sessions: [AgentSession] = []
    public var selectedSession: AgentSession?
    public var agentViewModels: [UUID: AgentViewModel] = [:]
    public var providerProfiles: [ProviderProfile] = []
    public var selectedProviderProfileID: String = ""
    public var lastUsedProviderProfileID: String?
    public var providerBaseURL: String = "http://127.0.0.1:5801"
    public var modelName: String = ""
    public var temperature: Double = 0.7
    public var maxTokens: Int = 8192
    public var requestTimeout: Double = 120.0
    public var projectFolderURL: URL?
    public let modelPreferences = ModelPreferences()
    public var mcpServers: [MCPServer] = []
    public var mcpActiveTools: [any Tool] = []
    public var mcpToolCache: [String: [MCPToolInfo]] = [:]
    public var mcpServerHealth: [String: MCPServerHealthState] = [:]
    public var mcpToolRevision: Int = 0
    public var uiTestMCPDiagnostics: String = ""
    public var providerFactory: ((String, AgentSession?) -> any Provider)?
    public var subAgentDefinitions: [SubAgentDefinition] = []
    let subAgentConcurrencyLimiter = SubAgentConcurrencyLimiter(max: 3)
    public var cachedModelCatalogs: [String: ModelCatalog] = [:]
    private let defaultSystemPrompt = "You are a helpful assistant."
    private let credentialStore: any ProviderCredentialStore

    public init(credentialStore: any ProviderCredentialStore = KeychainProviderCredentialStore()) {
        self.credentialStore = credentialStore
        loadSettings()
        if ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] == "1" {
            configureForUITests()
        }
        let lastModel = UserDefaults.standard.string(forKey: "lastSelectedModel")
        if sessions.isEmpty {
            let defaultSession = AgentSession(title: "Default")
            defaultSession.selectedProviderID = defaultProviderIDForNewSession()
            if let model = lastModel { defaultSession.selectedModel = model }
            sessions = [defaultSession]
            selectedSession = defaultSession
        } else {
            selectedSession = sessions.first
            if
                let session = selectedSession,
                session.selectedModel.isEmpty,
                let model = lastModel
            {
                session.selectedModel = model
            }
        }
        normalizeProviderSelection()
        if ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] != "1" {
            Task { await refreshMCPTools() }
            Task { await refreshModelCatalogs() }
        }
    }

    public func refreshModelCatalogs() async {
        for profile in providerProfiles {
            let token = authToken(for: profile.id)
            do {
                let catalog = try await ModelCatalogService().fetchCatalog(for: profile, authToken: token)
                cachedModelCatalogs[profile.id] = catalog
            } catch {
                cachedModelCatalogs.removeValue(forKey: profile.id)
            }
        }
    }

    public func modelCount(for providerID: String) -> Int {
        guard let catalog = cachedModelCatalogs[providerID] else { return 0 }
        return catalog.local.count + catalog.remote.count
    }

    public func makeAgentProvider(for modelID: String, session: AgentSession? = nil) -> any Provider {
        if let factory = providerFactory {
            return factory(modelID, session)
        }
        if ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] == "1" {
            return UITestProvider(modelID: modelID)
        }
        let profile = resolvedProviderProfile(for: session) ?? ProviderProfile.defaultLocal(baseURL: providerBaseURL)
        return OpenAIProvider(
            name: profile.name,
            api: "openai-completions",
            modelID: modelID,
            baseURL: URL(string: profile.baseURL) ?? URL(string: "http://127.0.0.1:5801")!,
            authToken: credentialStore.authToken(for: profile.id),
            timeoutIntervalForRequest: requestTimeout
        )
    }

    public func makeAgentViewModel(for modelID: String) -> AgentViewModel {
        let session = AgentSession(title: "Factory")
        session.selectedProviderID = defaultProviderIDForNewSession()
        return makeAgentViewModel(for: modelID, session: session)
    }

    public func agentViewModel(for session: AgentSession) -> AgentViewModel {
        if let existing = agentViewModels[session.id] {
            return existing
        }
        let modelID = resolvedModelID(for: session)
        let viewModel = makeAgentViewModel(for: modelID, session: session)
        viewModel.restoreSession(id: session.id, messages: session.messages.map(Message.init))
        agentViewModels[session.id] = viewModel
        return viewModel
    }

    public func makeAgentViewModel(for session: AgentSession) -> AgentViewModel {
        let modelID = resolvedModelID(for: session)
        let viewModel = makeAgentViewModel(for: modelID, session: session)
        viewModel.restoreSession(id: session.id, messages: session.messages.map(Message.init))
        return viewModel
    }

    public func makeAgentViewModel(for modelID: String, session: AgentSession) -> AgentViewModel {
        let workdir = projectFolderURL?.path
        var tools: [any Tool] = [
            ReadTool(workingDirectory: workdir),
            WriteTool(workingDirectory: workdir),
            EditTool(workingDirectory: workdir),
            ShellTool(workingDirectory: workdir)
        ] + mcpActiveTools

        if !subAgentDefinitions.isEmpty {
            let fallbackURL = URL(string: "http://127.0.0.1:5801")!
            let subAgentTool = SubAgentTool(
                definitions: subAgentDefinitions,
                providerFactory: { @MainActor @Sendable [weak self, modelID, session] in
                    guard let self else {
                        return OpenAIProvider(
                            name: "fallback", api: "openai-completions",
                            modelID: modelID, baseURL: fallbackURL, authToken: nil
                        )
                    }
                    return makeAgentProvider(for: modelID, session: session)
                },
                allTools: ToolRegistry(tools: tools),
                limiter: subAgentConcurrencyLimiter
            )
            tools.append(subAgentTool)
        }

        let provider = makeAgentProvider(for: modelID, session: session)
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: tools),
            config: AgentConfig(
                systemPrompt: defaultSystemPrompt,
                temperature: temperature,
                maxTokens: maxTokens
            )
        )
        let viewModel = AgentViewModel(
            agent: agent,
            systemPrompt: defaultSystemPrompt,
            temperature: temperature,
            maxTokens: maxTokens,
            providerProfileID: resolvedProviderProfile(for: session)?.id ?? session.selectedProviderID
        )
        viewModel.projectPath = projectFolderURL?.path
        return viewModel.configuredForLifecycle(in: self)
    }

    public func reloadSubAgentDefinitions() {
        if let projectURL = projectFolderURL {
            let agentsURL = projectURL.appendingPathComponent("AGENTS.md")
            if
                let data = try? Data(contentsOf: agentsURL),
                let markdown = String(data: data, encoding: .utf8)
            {
                subAgentDefinitions = SubAgentLoader.parse(markdown)
                return
            }
        }
        subAgentDefinitions = []
    }

    public func authToken(for providerID: String) -> String? {
        credentialStore.authToken(for: providerID)
    }

    public func setAuthToken(_ token: String?, for providerID: String) {
        credentialStore.setAuthToken(token, for: providerID)
    }

    public func saveProviderProfile(_ profile: ProviderProfile, authToken: String?) {
        if let index = providerProfiles.firstIndex(where: { $0.id == profile.id }) {
            providerProfiles[index] = profile
        } else {
            providerProfiles.append(profile)
        }

        setAuthToken(authToken, for: profile.id)
        selectedProviderProfileID = profile.id
        lastUsedProviderProfileID = profile.id
        providerBaseURL = currentProviderProfile()?.baseURL ?? providerBaseURL
        saveSettings()
    }

    @discardableResult
    public func deleteProviderProfile(_ providerID: String) -> Bool {
        guard
            providerProfiles.count > 1,
            let index = providerProfiles.firstIndex(where: { $0.id == providerID }) else
        {
            return false
        }

        providerProfiles.remove(at: index)
        setAuthToken(nil, for: providerID)

        let fallbackProviderID = providerProfiles[0].id
        for session in sessions where session.selectedProviderID == providerID {
            selectProviderProfile(fallbackProviderID, for: session)
        }

        if selectedProviderProfileID == providerID {
            selectedProviderProfileID = fallbackProviderID
        }
        if lastUsedProviderProfileID == providerID {
            lastUsedProviderProfileID = fallbackProviderID
        }

        providerBaseURL = currentProviderProfile()?.baseURL ?? providerBaseURL
        saveSettings()
        return true
    }

    public func moveProviderProfile(from source: IndexSet, to destination: Int) {
        let moved = source.map { providerProfiles[$0] }
        let remaining = providerProfiles.enumerated()
            .filter { !source.contains($0.offset) }
            .map(\.element)
        let insertAt = destination - source.count(where: { $0 < destination })
        var result = remaining
        result.insert(contentsOf: moved, at: max(0, min(insertAt, result.count)))
        providerProfiles = result
        saveSettings()
    }

    public func saveMCPServer(_ server: MCPServer) {
        if let idx = mcpServers.firstIndex(where: { $0.id == server.id }) {
            mcpServers[idx] = server
        } else {
            mcpServers.append(server)
        }
        saveSettings()
        Task { await refreshMCPTools() }
    }

    public func deleteMCPServer(_ id: String) {
        mcpServers.removeAll { $0.id == id }
        saveSettings()
        Task { await refreshMCPTools() }
    }

    public func currentProviderProfile() -> ProviderProfile? {
        providerProfiles.first(where: { $0.id == selectedProviderProfileID }) ?? providerProfiles.first
    }

    public func resolvedProviderProfile(for session: AgentSession?) -> ProviderProfile? {
        if
            let providerID = session?.selectedProviderID, !providerID.isEmpty,
            let profile = providerProfiles.first(where: { $0.id == providerID })
        {
            return profile
        }
        return currentProviderProfile()
    }

    public func defaultProviderIDForNewSession() -> String {
        if providerProfiles.count == 1, let only = providerProfiles.first?.id {
            selectedProviderProfileID = only
            lastUsedProviderProfileID = only
            return only
        }

        if
            let lastUsedProviderProfileID,
            providerProfiles.contains(where: { $0.id == lastUsedProviderProfileID })
        {
            selectedProviderProfileID = lastUsedProviderProfileID
            return lastUsedProviderProfileID
        }

        let fallback = currentProviderProfile()?.id ?? providerProfiles.first?.id ?? ""
        selectedProviderProfileID = fallback
        lastUsedProviderProfileID = fallback
        return fallback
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
        guard providerProfiles.contains(where: { $0.id == providerID }) else { return }
        session.selectedProviderID = providerID
        selectedProviderProfileID = providerID
        lastUsedProviderProfileID = providerID

        rebuildAgentViewModel(for: session, ifNotStreaming: true)

        saveSession(session)
    }

    private func normalizeProviderSelection() {
        if providerProfiles.isEmpty {
            providerProfiles = [ProviderProfile.defaultLocal(baseURL: providerBaseURL)]
        }

        if !providerProfiles.contains(where: { $0.id == selectedProviderProfileID }) {
            selectedProviderProfileID = providerProfiles[0].id
        }

        if
            let lastUsedProviderProfileID,
            !providerProfiles.contains(where: { $0.id == lastUsedProviderProfileID })
        {
            self.lastUsedProviderProfileID = selectedProviderProfileID
        } else if lastUsedProviderProfileID == nil {
            lastUsedProviderProfileID = selectedProviderProfileID
        }

        for session in sessions where session.selectedProviderID.isEmpty {
            session.selectedProviderID = defaultProviderIDForNewSession()
        }
    }
}

// MARK: - Session Lifecycle

public extension AppState {
    func newSession() {
        autoTitleIfNeeded()
        let session = AgentSession()
        session.selectedProviderID = defaultProviderIDForNewSession()
        if let model = UserDefaults.standard.string(forKey: "lastSelectedModel") {
            session.selectedModel = model
        }
        sessions.append(session)
        selectedSession = session
        saveSession(session)
    }

    func deleteSession(at index: Int) {
        guard sessions.indices.contains(index) else { return }
        let removed = sessions.remove(at: index)
        agentViewModels.removeValue(forKey: removed.id)
        SessionStore.delete(removed.id)
        if selectedSession?.id == removed.id {
            selectedSession = sessions.first
        }
    }

    func saveCurrentSession() {
        guard let session = selectedSession else { return }
        saveSession(session)
    }

    func autoTitleIfNeeded() {
        guard let session = selectedSession else { return }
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

    func exportSession(_ session: AgentSession) -> URL? {
        let data = session.snapshot()
        guard let json = try? JSONEncoder().encode(data) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "\(session.title.replacingOccurrences(of: " ", with: "_"))_\(Date().timeIntervalSince1970).pichat"
            )
        try? json.write(to: url)
        return url
    }

    func importSession(from url: URL) -> AgentSession? {
        guard
            let data = try? Data(contentsOf: url),
            let sessionData = try? JSONDecoder().decode(SessionData.self, from: data) else { return nil }
        let session = AgentSession(id: UUID(), title: sessionData.title)
        session.restore(from: sessionData)
        sessions.append(session)
        SessionStore.save(session.snapshot())
        return session
    }
}

// MARK: - Session Management

public extension AppState {
    func syncSession(_ session: AgentSession, from viewModel: AgentViewModel) {
        session.selectedModel = viewModel.modelID
        session.selectedProviderID = viewModel.providerProfileID
        if !viewModel.providerProfileID.isEmpty {
            selectedProviderProfileID = viewModel.providerProfileID
            lastUsedProviderProfileID = viewModel.providerProfileID
        }
        session.messages = viewModel.messages.map(ChatMessage.init)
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
        let lastModel = UserDefaults.standard.string(forKey: "lastSelectedModel") ?? ""
        if !lastModel.isEmpty {
            session.selectedModel = lastModel
        }
        return lastModel
    }

    var hasModelName: Bool {
        let stored = modelName
        if !stored.isEmpty { return true }
        if let last = UserDefaults.standard.string(forKey: "lastSelectedModel"), !last.isEmpty {
            modelName = last
            return true
        }
        return false
    }

    func isSessionStreaming(_ session: AgentSession) -> Bool {
        agentViewModels[session.id]?.isStreaming ?? false
    }

    func evictFinishedViewModel(for sessionID: UUID) {
        guard sessions.first(where: { $0.id == sessionID })?.id != selectedSession?.id else { return }
        agentViewModels.removeValue(forKey: sessionID)
    }

    func selectModel(_ modelID: String) {
        if let session = selectedSession {
            session.selectedModel = modelID
            agentViewModels.removeValue(forKey: session.id)
        }
        modelName = modelID
        UserDefaults.standard.set(modelID, forKey: "lastSelectedModel")
    }
}

// MARK: - Session Persistence

extension AppState {
    func sessionPersistenceDir() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("PiChat/Sessions")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public func saveSettings() {
        if let encodedProfiles = try? JSONEncoder().encode(providerProfiles) {
            UserDefaults.standard.set(encodedProfiles, forKey: "providerProfiles")
        }
        if let data = try? JSONEncoder().encode(mcpServers) {
            UserDefaults.standard.set(data, forKey: "mcpServers")
        }
        UserDefaults.standard.set(selectedProviderProfileID, forKey: "selectedProviderProfileID")
        UserDefaults.standard.set(lastUsedProviderProfileID, forKey: "lastUsedProviderProfileID")
        UserDefaults.standard.set(providerBaseURL, forKey: "providerBaseURL")
        UserDefaults.standard.set(modelName, forKey: "modelName")
        UserDefaults.standard.set(temperature, forKey: "temperature")
        UserDefaults.standard.set(maxTokens, forKey: "maxTokens")
        UserDefaults.standard.set(requestTimeout, forKey: "requestTimeout")
        UserDefaults.standard.set(projectFolderURL?.path, forKey: "projectFolderPath")
    }

    func loadSettings() {
        providerBaseURL = UserDefaults.standard.string(forKey: "providerBaseURL") ?? "http://127.0.0.1:5801"
        if
            let data = UserDefaults.standard.data(forKey: "providerProfiles"),
            let decoded = try? JSONDecoder().decode([ProviderProfile].self, from: data),
            !decoded.isEmpty
        {
            providerProfiles = decoded
        } else {
            providerProfiles = [ProviderProfile.defaultLocal(baseURL: providerBaseURL)]
        }
        selectedProviderProfileID = UserDefaults.standard.string(forKey: "selectedProviderProfileID")
            ?? providerProfiles.first?.id ?? ""
        lastUsedProviderProfileID = UserDefaults.standard.string(forKey: "lastUsedProviderProfileID")
            ?? selectedProviderProfileID
        modelName = UserDefaults.standard.string(forKey: "modelName") ?? ""
        temperature = UserDefaults.standard.double(forKey: "temperature")
        if temperature == 0 { temperature = 0.7 }
        maxTokens = UserDefaults.standard.integer(forKey: "maxTokens")
        if maxTokens == 0 { maxTokens = 8192 }
        requestTimeout = UserDefaults.standard.double(forKey: "requestTimeout")
        if requestTimeout == 0 { requestTimeout = 120.0 }
        if
            let projectFolderPath = UserDefaults.standard.string(forKey: "projectFolderPath"),
            !projectFolderPath.isEmpty
        {
            projectFolderURL = URL(fileURLWithPath: projectFolderPath)
        }
        reloadSubAgentDefinitions()
        loadSessions()
        normalizeProviderSelection()
        if
            let data = UserDefaults.standard.data(forKey: "mcpServers"),
            let decoded = try? JSONDecoder().decode([MCPServer].self, from: data)
        {
            mcpServers = decoded
        }
    }

    func saveSession(_ session: AgentSession) {
        session.updatedAt = Date()
        SessionStore.save(session.snapshot())
    }

    func loadSessions() {
        let manifests = SessionStore.listSessions()
        var loaded: [AgentSession] = []
        for manifest in manifests {
            guard let data = manifest.load() else {
                // Delete orphaned/corrupted session files (e.g. old PersistedSession format)
                SessionStore.delete(manifest.id)
                continue
            }
            let session = AgentSession(id: manifest.id, title: data.title)
            session.restore(from: data)
            loaded.append(session)
        }
        sessions = loaded
    }
}

private extension AgentViewModel {
    func configuredForLifecycle(in appState: AppState) -> AgentViewModel {
        onStreamingComplete = { [weak appState] vm in
            guard let appState else { return }
            if let session = appState.sessions.first(where: { $0.id == vm.sessionID }) {
                appState.syncSession(session, from: vm)
                appState.rebuildAgentViewModel(for: session, ifNotStreaming: true)
            }
            appState.evictFinishedViewModel(for: vm.sessionID)
        }
        return self
    }
}

private extension Message {
    init(_ chatMessage: ChatMessage) {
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
            )) })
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
