import Foundation

@MainActor
@Observable
public final class AppState {
    public var sessions: [AgentSession] = []
    public var selectedSession: AgentSession?
    public var providerBaseURL: String = "http://127.0.0.1:5801"
    public var modelName: String = ""
    public var temperature: Double = 0.7
    public var maxTokens: Int = 8192
    public var projectFolderURL: URL?
    public let modelPreferences = ModelPreferences()

    public init() {
        loadSettings()
        let lastModel = UserDefaults.standard.string(forKey: "lastSelectedModel")
        if sessions.isEmpty {
            let defaultSession = AgentSession(title: "Default")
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
    }

    public func newSession() {
        autoTitleIfNeeded()
        let session = AgentSession()
        if let model = UserDefaults.standard.string(forKey: "lastSelectedModel") {
            session.viewModel.selectedModel = model
        }
        sessions.append(session)
        selectedSession = session
        saveSession(session)
    }

    public func makeProvider() -> any LLMProvider {
        MLXProvider(baseURL: URL(string: providerBaseURL)!)
    }

    public func makeAgentService(for modelID: String = "") -> AgentService {
        let tools: [any Tool] = [
            ReadTool(),
            WriteTool(),
            EditTool(),
            ZshTool()
        ]
        let format = ModelFormatConfig.detect(for: modelID)
        return AgentService(
            provider: makeProvider(),
            toolRegistry: ToolRegistry(tools: tools),
            strategy: format.toolCallStrategy
        )
    }

    public func makeAgentProvider(for modelID: String) -> any Provider {
        OpenAIProvider(
            name: "local",
            api: "openai-completions",
            modelID: modelID,
            baseURL: URL(string: providerBaseURL)!,
            authToken: nil
        )
    }

    public func makeAgentViewModel(for modelID: String) -> AgentViewModel {
        let tools: [any Tool] = [
            ReadTool(),
            WriteTool(),
            EditTool(),
            ZshTool()
        ]
        let provider = makeAgentProvider(for: modelID)
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: tools)
        )
        let persistence = JSONLSessionStore(
            directory: sessionPersistenceDir()
        )
        return AgentViewModel(agent: agent, persistence: persistence)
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

    public func deleteSession(at index: Int) {
        guard sessions.indices.contains(index) else { return }
        let removed = sessions.remove(at: index)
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
                for try await chunk in makeProvider().stream(request) {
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
        UserDefaults.standard.set(providerBaseURL, forKey: "providerBaseURL")
        UserDefaults.standard.set(modelName, forKey: "modelName")
        UserDefaults.standard.set(temperature, forKey: "temperature")
        UserDefaults.standard.set(maxTokens, forKey: "maxTokens")
    }

    private func loadSettings() {
        providerBaseURL = UserDefaults.standard.string(forKey: "providerBaseURL") ?? "http://127.0.0.1:5801"
        temperature = UserDefaults.standard.double(forKey: "temperature")
        if temperature == 0 { temperature = 0.7 }
        maxTokens = UserDefaults.standard.integer(forKey: "maxTokens")
        if maxTokens == 0 { maxTokens = 8192 }
        loadSessions()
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
