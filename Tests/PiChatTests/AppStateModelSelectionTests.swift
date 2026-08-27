import Foundation
@testable import PiChat
import Testing

struct AppStateModelSelectionTests {
    @MainActor
    private func makeState() -> (test: TestAppState, state: AppState) {
        let test = TestAppState()
        test.state.providerService.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            )
        ]
        test.state.providerService.selectedProviderProfileID = "local"
        return (test, test.state)
    }

    @MainActor
    @Test func `select model updates model name`() {
        let (test, state) = makeState()
        defer { test.cleanup() }
        state.selectModel("new-model")
        #expect(state.modelName == "new-model")
    }

    @MainActor
    @Test func `select model updates selected session model`() {
        let (test, state) = makeState()
        defer { test.cleanup() }
        let session = AgentSession(title: "Test")
        session.selectedProviderID = "local"
        state.sessionService.sessions = [session]
        state.sessionService.selectedSession = session

        state.selectModel("qwen3-8b")

        #expect(session.selectedModel == "qwen3-8b")
    }

    @MainActor
    @Test func `select model rebuilds cached agent view model`() {
        let (test, state) = makeState()
        defer { test.cleanup() }
        let session = AgentSession(title: "Test")
        session.selectedProviderID = "local"
        session.selectedModel = "old-model"
        state.sessionService.sessions = [session]
        state.sessionService.selectedSession = session

        let original = state.agentViewModel(for: session)

        state.selectModel("new-model")

        #expect(state.sessionService.agentViewModels[session.id] !== original)
        #expect(state.sessionService.agentViewModels[session.id]?.modelID == "new-model")
    }

    @MainActor
    @Test func `select model with no session only updates model name`() {
        let (test, state) = makeState()
        defer { test.cleanup() }
        state.sessionService.selectedSession = nil

        state.selectModel("phi-4")

        #expect(state.modelName == "phi-4")
    }

    @MainActor
    @Test func `select model persists to user defaults`() {
        let (test, state) = makeState()
        defer { test.cleanup() }
        state.selectModel("gemma-3-4b")

        #expect(test.defaults.string(forKey: "lastSelectedModel") == "gemma-3-4b")
    }

    @MainActor
    @Test func `selecting a model atomically updates its serving provider`() {
        let (test, state) = makeState()
        defer { test.cleanup() }
        state.providerService.providerProfiles.append(ProviderProfile(
            id: "spark",
            name: "DGX Spark",
            kind: .openAICompatible,
            baseURL: "http://192.168.0.87:8000/v1"
        ))
        let session = AgentSession(title: "DGX")
        session.selectedProviderID = "local"
        session.selectedModel = "local-model"
        state.sessionService.sessions = [session]
        state.sessionService.selectedSession = session
        let original = state.agentViewModel(for: session)

        state.selectModel("deepseek-v4-flash-0731", providerID: "spark")

        #expect(session.selectedModel == "deepseek-v4-flash-0731")
        #expect(session.selectedProviderID == "spark")
        #expect(state.providerService.selectedProviderProfileID == "spark")
        #expect(state.providerService.lastUsedProviderProfileID == "spark")
        #expect(state.sessionService.agentViewModels[session.id] !== original)
        #expect(state.sessionService.agentViewModels[session.id]?.modelID == "deepseek-v4-flash-0731")
        #expect(state.sessionService.agentViewModels[session.id]?.providerProfileID == "spark")
        #expect(SessionStore.load(session.id, directory: test.sessionDir)?.selectedModel == "deepseek-v4-flash-0731")
        #expect(SessionStore.load(session.id, directory: test.sessionDir)?.selectedProviderID == "spark")
    }
}
