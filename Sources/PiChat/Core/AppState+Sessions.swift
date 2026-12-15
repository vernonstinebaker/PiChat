import Foundation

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

    func autoTitleIfNeeded() {
        guard
            let session = sessionService.selectedSession,
            session.title == "New Session" || session.title == "Default" else { return }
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
