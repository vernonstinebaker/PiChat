import Foundation
import Observation

@MainActor
@Observable
public final class SessionService {
    public var sessions: [AgentSession] = []
    public var selectedSession: AgentSession?
    public var agentViewModels: [UUID: AgentViewModel] = [:]

    /// Factory closure — AppState provides this to create AgentViewModels
    /// with full provider/config context.
    public var makeViewModel: (@MainActor (AgentSession) -> AgentViewModel)?

    public init() {}

    // MARK: - Selection

    public func selectSession(_ session: AgentSession) {
        selectedSession = session
    }

    // MARK: - CRUD

    @discardableResult
    public func newSession(defaultProviderID: String, defaultModelID: String = "") -> AgentSession {
        let session = AgentSession()
        session.selectedProviderID = defaultProviderID
        session.selectedModel = defaultModelID
        sessions.append(session)
        selectedSession = session
        return session
    }

    public func deleteSession(_ session: AgentSession) {
        sessions.removeAll { $0.id == session.id }
        agentViewModels.removeValue(forKey: session.id)
        if selectedSession?.id == session.id {
            selectedSession = sessions.first
        }
    }

    // MARK: - ViewModel Lifecycle

    public func agentViewModel(for session: AgentSession) -> AgentViewModel {
        if let existing = agentViewModels[session.id] {
            return existing
        }
        let vm = makeViewModel?(session) ?? makeFallbackViewModel(for: session)
        let messages = session.messages.map { Message(from: $0) }
        vm.restoreSession(id: session.id, messages: messages)
        agentViewModels[session.id] = vm
        return vm
    }

    public func rebuildViewModel(for session: AgentSession, ifNotStreaming: Bool) {
        guard let existing = agentViewModels[session.id] else { return }
        if ifNotStreaming, existing.isStreaming {
            return
        }

        let rebuilt = makeViewModel?(session) ?? makeFallbackViewModel(for: session)
        rebuilt.restoreSession(
            id: session.id,
            messages: existing.messages,
            context: existing.contextSnapshot
        )
        rebuilt.temperature = existing.temperature
        rebuilt.maxTokens = existing.maxTokens
        rebuilt.compactionEnabled = existing.compactionEnabled
        rebuilt.resolveContextWindow = existing.resolveContextWindow
        rebuilt.systemPrompt = existing.systemPrompt
        rebuilt.projectPath = existing.projectPath
        agentViewModels[session.id] = rebuilt
    }

    public func rebuildAllViewModelsForToolChange() {
        for session in sessions {
            rebuildViewModel(for: session, ifNotStreaming: true)
        }
    }

    public func evictFinishedViewModel(for sessionID: UUID) {
        guard sessions.first(where: { $0.id == sessionID })?.id != selectedSession?.id else { return }
        agentViewModels.removeValue(forKey: sessionID)
    }

    public func isSessionStreaming(_ session: AgentSession) -> Bool {
        agentViewModels[session.id]?.isStreaming ?? false
    }

    // MARK: - Helpers

    private func makeFallbackViewModel(for session: AgentSession) -> AgentViewModel {
        let provider = UITestProvider(modelID: session.selectedModel.isEmpty ? "fallback" : session.selectedModel)
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(systemPrompt: "", temperature: 0.7, maxTokens: 8192),
            initialMessages: session.messages.map { Message(from: $0) }
        )
        return AgentViewModel(
            agent: agent,
            systemPrompt: "",
            temperature: 0.7,
            maxTokens: 8192,
            providerProfileID: session.selectedProviderID
        )
    }
}
