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

    public func makeAgentService() -> AgentService {
        let tools: [any Tool] = [
            ReadTool(),
            WriteTool(),
            EditTool(),
            ZshTool()
        ]
        return AgentService(
            provider: makeProvider(),
            toolRegistry: ToolRegistry(tools: tools)
        )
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
