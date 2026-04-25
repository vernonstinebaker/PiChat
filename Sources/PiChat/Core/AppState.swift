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

    public init() {
        let defaultSession = AgentSession(title: "Default")
        sessions = [defaultSession]
        selectedSession = defaultSession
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
        let session = AgentSession()
        sessions.append(session)
        selectedSession = session
    }
}
