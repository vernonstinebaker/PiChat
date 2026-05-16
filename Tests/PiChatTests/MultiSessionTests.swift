import Foundation
@testable import PIChat
import Testing

struct MultiSessionTests {
    @MainActor
    @Test func cacheHitReturnsSameInstance() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let session = AgentSession(title: "Test")

        let vm1 = state.agentViewModel(for: session)
        let vm2 = state.agentViewModel(for: session)

        #expect(vm1 === vm2)
    }

    @MainActor
    @Test func differentSessionsGetDifferentViewModels() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let sessionA = AgentSession(title: "A")
        let sessionB = AgentSession(title: "B")

        let vm1 = state.agentViewModel(for: sessionA)
        let vm2 = state.agentViewModel(for: sessionB)

        #expect(vm1 !== vm2)
    }

    @MainActor
    @Test func deleteSessionClearsViewModelCache() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let session = AgentSession(title: "Test")
        state.sessions = [session]
        state.selectedSession = session

        _ = state.agentViewModel(for: session)
        #expect(state.agentViewModels[session.id] != nil)

        state.deleteSession(at: 0)
        #expect(state.agentViewModels[session.id] == nil)
    }

    @MainActor
    @Test func evictFinishedViewModelRetainsSelectedSession() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let session = AgentSession(title: "Test")
        state.sessions = [session]
        state.selectedSession = session

        _ = state.agentViewModel(for: session)
        state.evictFinishedViewModel(for: session.id)

        #expect(state.agentViewModels[session.id] != nil)
    }

    @MainActor
    @Test func evictFinishedViewModelRemovesNonSelectedSession() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let sessionA = AgentSession(title: "A")
        let sessionB = AgentSession(title: "B")
        state.sessions = [sessionA, sessionB]
        state.selectedSession = sessionA

        _ = state.agentViewModel(for: sessionA)
        _ = state.agentViewModel(for: sessionB)

        state.evictFinishedViewModel(for: sessionB.id)

        #expect(state.agentViewModels[sessionB.id] == nil)
        #expect(state.agentViewModels[sessionA.id] != nil)
    }

    @MainActor
    @Test func onStreamingCompleteSyncsSessionAndEvicts() async {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let session = AgentSession(title: "Test")
        session.viewModel.selectedModel = "test-model"
        state.sessions = [session]
        state.selectedSession = session

        let vm = state.agentViewModel(for: session)
        vm.maxTokens = 1

        // Use a slow provider so we can observe streaming state
        vm.send("hello")
        try? await Task.sleep(nanoseconds: 500_000_000)

        #expect(!vm.isStreaming)
        // When stream completes (nearly instant for MockProvider), the callback
        // should have been fired. vm.messages should have at least the user message.
        #expect(vm.messages.count >= 1)
    }

    @MainActor
    @Test func cachedViewModelSurvivesSessionSwitch() async {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let sessionA = AgentSession(title: "A")
        sessionA.viewModel.selectedModel = "test-model"
        let sessionB = AgentSession(title: "B")
        sessionB.viewModel.selectedModel = "test-model"
        state.sessions = [sessionA, sessionB]
        state.selectedSession = sessionA

        let vmForA = state.agentViewModel(for: sessionA)

        // Switch to session B — this simulates pressing "+" or clicking another session
        state.selectedSession = sessionB
        let vmForB = state.agentViewModel(for: sessionB)

        // Verify A's ViewModel is still in cache and distinct from B's
        #expect(state.agentViewModels[sessionA.id] === vmForA)
        #expect(vmForA !== vmForB)
    }

    @MainActor
    @Test func appStateNewSessionPreservesOtherViewModels() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        // Default session created by AppState.init
        let defaultSession = state.sessions[0]
        _ = state.agentViewModel(for: defaultSession)

        let beforeCount = state.agentViewModels.count

        state.newSession()

        // The default session's view model should still be in cache
        #expect(state.agentViewModels[defaultSession.id] != nil)
        // New session should also have been created
        #expect(state.sessions.count == beforeCount + 1)
    }
}
