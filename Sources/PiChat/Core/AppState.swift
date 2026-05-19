import Foundation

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
    private let defaultSystemPrompt = "You are a helpful assistant."
    private let credentialStore: any ProviderCredentialStore

    public init(credentialStore: any ProviderCredentialStore = KeychainProviderCredentialStore()) {
        self.credentialStore = credentialStore
        loadSettings()
        if ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] == "1" {
            if modelName.isEmpty {
                modelName = "ui-test-model"
            }
            let lastModel = UserDefaults.standard.string(forKey: "lastSelectedModel") ?? ""
            if lastModel.isEmpty {
                UserDefaults.standard.set(modelName, forKey: "lastSelectedModel")
            }
        }
        let lastModel = UserDefaults.standard.string(forKey: "lastSelectedModel")
        if sessions.isEmpty {
            let defaultSession = AgentSession(title: "Default")
            defaultSession.viewModel.selectedProviderID = defaultProviderIDForNewSession()
            if let model = lastModel { defaultSession.viewModel.selectedModel = model }
            sessions = [defaultSession]
            selectedSession = defaultSession
        } else {
            selectedSession = sessions.first
            if
                let session = selectedSession,
                session.viewModel.selectedModel.isEmpty,
                let model = lastModel
            {
                session.viewModel.selectedModel = model
            }
        }
        normalizeProviderSelection()
    }

    public func newSession() {
        autoTitleIfNeeded()
        let session = AgentSession()
        session.viewModel.selectedProviderID = defaultProviderIDForNewSession()
        if let model = UserDefaults.standard.string(forKey: "lastSelectedModel") {
            session.viewModel.selectedModel = model
        }
        sessions.append(session)
        selectedSession = session
        saveSession(session)
    }

    public func makeProvider() -> any LLMProvider {
        makeProvider(for: nil)
    }

    public func makeProvider(for session: AgentSession?) -> any LLMProvider {
        let profile = resolvedProviderProfile(for: session) ?? ProviderProfile.defaultLocal(baseURL: providerBaseURL)
        return OpenAICompatibleProvider(
            baseURL: URL(string: profile.baseURL)!,
            authToken: credentialStore.authToken(for: profile.id),
            timeoutIntervalForRequest: requestTimeout
        )
    }

    public func makeAgentService(for modelID: String = "", session: AgentSession? = nil) -> AgentService {
        let tools: [any Tool] = [
            ReadTool(),
            WriteTool(),
            EditTool(),
            ShellTool()
        ]
        let format = ModelFormatConfig.detect(for: modelID)
        return AgentService(
            provider: makeProvider(for: session),
            toolRegistry: ToolRegistry(tools: tools),
            strategy: format.toolCallStrategy
        )
    }

    public func makeAgentProvider(for modelID: String, session: AgentSession? = nil) -> any Provider {
        if ProcessInfo.processInfo.environment["PICHAT_UI_TEST_MODE"] == "1" {
            return UITestProvider(modelID: modelID)
        }
        let profile = resolvedProviderProfile(for: session) ?? ProviderProfile.defaultLocal(baseURL: providerBaseURL)
        return OpenAIProvider(
            name: profile.name,
            api: "openai-completions",
            modelID: modelID,
            baseURL: URL(string: profile.baseURL)!,
            authToken: credentialStore.authToken(for: profile.id),
            timeoutIntervalForRequest: requestTimeout
        )
    }

    public func makeAgentViewModel(for modelID: String) -> AgentViewModel {
        let session = AgentSession(title: "Factory")
        session.viewModel.selectedProviderID = defaultProviderIDForNewSession()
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
        let tools: [any Tool] = [
            ReadTool(),
            WriteTool(),
            EditTool(),
            ShellTool()
        ]
        let provider = makeAgentProvider(for: modelID, session: session)
        let systemPrompt = agentSystemPrompt(for: modelID)
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: tools),
            config: AgentConfig(
                systemPrompt: systemPrompt,
                temperature: temperature,
                maxTokens: maxTokens
            )
        )
        let persistence = JSONLSessionStore(
            directory: sessionPersistenceDir()
        )
        return AgentViewModel(
            agent: agent,
            systemPrompt: systemPrompt,
            temperature: temperature,
            maxTokens: maxTokens,
            providerProfileID: resolvedProviderProfile(for: session)?.id ?? session.viewModel.selectedProviderID,
            persistence: persistence
        ).configuredForLifecycle(in: self)
    }

    public func syncLegacySession(_ session: AgentSession, from viewModel: AgentViewModel) {
        session.viewModel.selectedModel = viewModel.modelID
        session.viewModel.selectedProviderID = viewModel.providerProfileID
        if !viewModel.providerProfileID.isEmpty {
            selectedProviderProfileID = viewModel.providerProfileID
            lastUsedProviderProfileID = viewModel.providerProfileID
        }
        session.viewModel.messages = viewModel.messages.map(ChatMessage.init)
        if
            let firstUserMessage = session.viewModel.messages.first(where: { $0.role == "user" }),
            session.title == "New Session" || session.title == "Default"
        {
            session.title = String(firstUserMessage.content.prefix(40)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        saveSession(session)
    }

    public func resolvedModelID(for session: AgentSession) -> String {
        if !session.viewModel.selectedModel.isEmpty {
            return session.viewModel.selectedModel
        }
        if !modelName.isEmpty {
            return modelName
        }
        let lastModel = UserDefaults.standard.string(forKey: "lastSelectedModel") ?? ""
        if !lastModel.isEmpty {
            session.viewModel.selectedModel = lastModel
        }
        return lastModel
    }

    func agentSystemPrompt(for modelID: String) -> String {
        let format = ModelFormatConfig.detect(for: modelID)
        var prompt = ProjectContext.buildSystemPrompt(
            base: defaultSystemPrompt,
            projectPath: projectFolderURL?.path
        )
        if !format.supportsReasoningContent {
            prompt += "\n<think>brief reasoning</think>\nyour final answer"
        }
        return prompt
    }

    public var hasModelName: Bool {
        let stored = modelName
        if !stored.isEmpty { return true }
        if let last = UserDefaults.standard.string(forKey: "lastSelectedModel"), !last.isEmpty {
            modelName = last
            return true
        }
        return false
    }

    private func sessionPersistenceDir() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first!
        let dir = appSupport.appendingPathComponent("PiChat/Sessions")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public func isSessionStreaming(_ session: AgentSession) -> Bool {
        agentViewModels[session.id]?.isStreaming ?? false
    }

    public func evictFinishedViewModel(for sessionID: UUID) {
        guard sessions.first(where: { $0.id == sessionID })?.id != selectedSession?.id else { return }
        agentViewModels.removeValue(forKey: sessionID)
    }

    public func deleteSession(at index: Int) {
        guard sessions.indices.contains(index) else { return }
        let removed = sessions.remove(at: index)
        agentViewModels.removeValue(forKey: removed.id)
        SessionStore.delete(removed.id)
        if selectedSession?.id == removed.id {
            selectedSession = sessions.first
        }
    }

    public func saveCurrentSession() {
        guard let session = selectedSession else { return }
        saveSession(session)
    }

    public func autoTitleIfNeeded() {
        guard let session = selectedSession else { return }
        guard session.title == "New Session" || session.title == "Default" else { return }
        let messages = session.viewModel.messages
        let userMessages = messages.filter { $0.role == "user" }
        guard userMessages.count >= 1 else { return }

        let content = userMessages.prefix(3).map(\.content).joined(separator: " ")
        let prompt = "Summarize this conversation into a 3-5 word title. Reply with ONLY the title, no quotes or punctuation.\n\n\(content)"

        let request = ChatCompletionRequest(
            model: session.viewModel.selectedModel,
            messages: [ChatMessage(role: "user", content: prompt)],
            maxTokens: 20,
            temperature: 0.3
        )

        Task {
            var title = ""
            do {
                for try await chunk in makeProvider(for: session).stream(request) {
                    if let content = chunk.deltaContent {
                        title += content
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

    private func saveSession(_ session: AgentSession) {
        session.updatedAt = Date()
        SessionStore.save(session.snapshot())
    }

    public func saveSettings() {
        if let encodedProfiles = try? JSONEncoder().encode(providerProfiles) {
            UserDefaults.standard.set(encodedProfiles, forKey: "providerProfiles")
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

    private func loadSettings() {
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
        loadSessions()
        normalizeProviderSelection()
    }

    private func loadSessions() {
        let manifests = SessionStore.listSessions()
        sessions = manifests.compactMap { manifest in
            guard let data = manifest.load() else { return nil }
            let session = AgentSession(id: manifest.id, title: data.title)
            session.restore(from: data)
            return session
        }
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
        guard providerProfiles.count > 1,
              let index = providerProfiles.firstIndex(where: { $0.id == providerID }) else {
            return false
        }

        providerProfiles.remove(at: index)
        setAuthToken(nil, for: providerID)

        let fallbackProviderID = providerProfiles[0].id
        for session in sessions where session.viewModel.selectedProviderID == providerID {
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

    public func currentProviderProfile() -> ProviderProfile? {
        providerProfiles.first(where: { $0.id == selectedProviderProfileID }) ?? providerProfiles.first
    }

    public func resolvedProviderProfile(for session: AgentSession?) -> ProviderProfile? {
        if let providerID = session?.viewModel.selectedProviderID, !providerID.isEmpty,
           let profile = providerProfiles.first(where: { $0.id == providerID }) {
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

        if let lastUsedProviderProfileID,
           providerProfiles.contains(where: { $0.id == lastUsedProviderProfileID }) {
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
        session.viewModel.selectedProviderID = providerID
        selectedProviderProfileID = providerID
        lastUsedProviderProfileID = providerID

        if let existing = agentViewModels[session.id] {
            let rebuilt = makeAgentViewModel(for: resolvedModelID(for: session), session: session)
            rebuilt.restoreSession(id: session.id, messages: existing.messages)
            rebuilt.temperature = existing.temperature
            rebuilt.maxTokens = existing.maxTokens
            rebuilt.systemPrompt = existing.systemPrompt
            agentViewModels[session.id] = rebuilt
        }

        saveSession(session)
    }

    private func normalizeProviderSelection() {
        if providerProfiles.isEmpty {
            providerProfiles = [ProviderProfile.defaultLocal(baseURL: providerBaseURL)]
        }

        if !providerProfiles.contains(where: { $0.id == selectedProviderProfileID }) {
            selectedProviderProfileID = providerProfiles[0].id
        }

        if let lastUsedProviderProfileID,
           !providerProfiles.contains(where: { $0.id == lastUsedProviderProfileID }) {
            self.lastUsedProviderProfileID = selectedProviderProfileID
        } else if self.lastUsedProviderProfileID == nil {
            self.lastUsedProviderProfileID = selectedProviderProfileID
        }

        for session in sessions where session.viewModel.selectedProviderID.isEmpty {
            session.viewModel.selectedProviderID = defaultProviderIDForNewSession()
        }
    }

    public func exportSession(_ session: AgentSession) -> URL? {
        let data = session.snapshot()
        guard let json = try? JSONEncoder().encode(data) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "\(session.title.replacingOccurrences(of: " ", with: "_"))_\(Date().timeIntervalSince1970).pichat"
            )
        try? json.write(to: url)
        return url
    }

    public func importSession(from url: URL) -> AgentSession? {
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

private extension AgentViewModel {
    func configuredForLifecycle(in appState: AppState) -> AgentViewModel {
        onStreamingComplete = { [weak appState] vm in
            guard let appState else { return }
            if let session = appState.sessions.first(where: { $0.id == vm.sessionID }) {
                appState.syncLegacySession(session, from: vm)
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
