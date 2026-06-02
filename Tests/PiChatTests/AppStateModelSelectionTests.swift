import Foundation
@testable import PIChat
import Testing

struct AppStateModelSelectionTests {
    @MainActor
    private func makeState() -> AppState {
        let state = AppState()
        state.providerService.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            )
        ]
        state.providerService.selectedProviderProfileID = "local"
        return state
    }

    @MainActor
    @Test func selectModelUpdatesModelName() {
        let state = makeState()
        state.selectModel("new-model")
        #expect(state.modelName == "new-model")
    }

    @MainActor
    @Test func selectModelUpdatesSelectedSessionModel() {
        let state = makeState()
        let session = AgentSession(title: "Test")
        session.selectedProviderID = "local"
        state.sessionService.sessions = [session]
        state.sessionService.selectedSession = session

        state.selectModel("qwen3-8b")

        #expect(session.selectedModel == "qwen3-8b")
    }

    @MainActor
    @Test func selectModelInvalidatesAgentViewModelCache() {
        let state = makeState()
        let session = AgentSession(title: "Test")
        session.selectedProviderID = "local"
        session.selectedModel = "old-model"
        state.sessionService.sessions = [session]
        state.sessionService.selectedSession = session

        _ = state.agentViewModel(for: session)
        #expect(state.sessionService.agentViewModels[session.id] != nil)

        state.selectModel("new-model")

        #expect(state.sessionService.agentViewModels[session.id] == nil)
    }

    @MainActor
    @Test func selectModelWithNoSessionOnlyUpdatesModelName() {
        let state = makeState()
        state.sessionService.selectedSession = nil

        state.selectModel("phi-4")

        #expect(state.modelName == "phi-4")
    }

    @MainActor
    @Test func selectModelPersistsToUserDefaults() {
        let previous = UserDefaults.standard.string(forKey: "lastSelectedModel")
        defer {
            UserDefaults.standard.set(previous, forKey: "lastSelectedModel")
        }

        let state = makeState()
        state.selectModel("gemma-3-4b")

        #expect(UserDefaults.standard.string(forKey: "lastSelectedModel") == "gemma-3-4b")
    }
}
