import Foundation

@MainActor
@Observable
public final class AppState {
    public var sessions: [AgentSession] = []
    public var selectedSession: AgentSession?
    public var providerBaseURL: String = "http://127.0.0.1:5801"
    public var modelName: String = "mlx-community/Qwen3.6-27B-8bit"
    public var temperature: Double = 0.7
    public var maxTokens: Int = 8192
    public var projectFolderURL: URL?
    public let modelPreferences = ModelPreferences()

    public init() {
        loadSettings()
        if sessions.isEmpty {
            let defaultSession = AgentSession(title: "Default", defaultModel: modelName)
            sessions = [defaultSession]
            selectedSession = defaultSession
        } else {
            selectedSession = sessions.first
        }
    }

    public func makeProvider() -> any LLMProvider {
        MLXProvider(
            baseURL: URL(string: providerBaseURL)!,
            modelName: modelName
        )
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

    public func newSession() {
        let session = AgentSession(defaultModel: modelName)
        sessions.append(session)
        selectedSession = session
        saveSessions()
    }

    public func deleteSession(at index: Int) {
        guard sessions.indices.contains(index) else { return }
        let removed = sessions.remove(at: index)
        if selectedSession?.id == removed.id {
            selectedSession = sessions.first
        }
        saveSessions()
    }

    public func saveSettings() {
        UserDefaults.standard.set(providerBaseURL, forKey: "providerBaseURL")
        UserDefaults.standard.set(modelName, forKey: "modelName")
        UserDefaults.standard.set(temperature, forKey: "temperature")
        UserDefaults.standard.set(maxTokens, forKey: "maxTokens")
    }

    private func loadSettings() {
        providerBaseURL = UserDefaults.standard.string(forKey: "providerBaseURL") ?? "http://127.0.0.1:5801"
        modelName = UserDefaults.standard.string(forKey: "modelName") ?? "mlx-community/Qwen3.6-27B-8bit"
        temperature = UserDefaults.standard.double(forKey: "temperature")
        if temperature == 0 { temperature = 0.7 }
        maxTokens = UserDefaults.standard.integer(forKey: "maxTokens")
        if maxTokens == 0 { maxTokens = 8192 }
        loadSessions()
    }

    private func saveSessions() {
        let titles = sessions.map(\.title)
        UserDefaults.standard.set(titles, forKey: "sessionTitles")
    }

    private func loadSessions() {
        let titles = UserDefaults.standard.stringArray(forKey: "sessionTitles") ?? []
        if titles.isEmpty { return }
        sessions = titles.map { AgentSession(title: $0, defaultModel: modelName) }
    }
}
