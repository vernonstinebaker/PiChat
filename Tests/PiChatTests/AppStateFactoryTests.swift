import Foundation
@testable import PIChat
import Testing

struct AppStateFactoryTests {
    @MainActor
    @Test func makeAgentProviderReturnsCorrectType() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let provider = state.makeAgentProvider(for: "test-model")
        #expect(provider.name == "local")
        #expect(provider.modelID == "test-model")
        #expect(provider.api == "openai-completions")
    }

    @MainActor
    @Test func makeAgentViewModelCreatesViewModel() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let vm = state.makeAgentViewModel(for: "gpt-4")
        #expect(vm.messages.isEmpty)
        #expect(!vm.isStreaming)
    }

    @MainActor
    @Test func hasModelNameReturnsFalseWhenEmpty() {
        let state = AppState()
        state.modelName = ""
        UserDefaults.standard.removeObject(forKey: "lastSelectedModel")
        #expect(!state.hasModelName)
    }
}
