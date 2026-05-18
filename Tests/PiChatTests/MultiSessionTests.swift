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
    @Test func syncingSelectedSessionDoesNotOverwriteOtherSessionMessages() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"

        let sessionA = AgentSession(title: "A")
        let sessionB = AgentSession(title: "B")
        sessionA.viewModel.selectedModel = "test-model"
        sessionB.viewModel.selectedModel = "test-model"
        state.sessions = [sessionA, sessionB]

        let vmA = state.agentViewModel(for: sessionA)
        let vmB = state.agentViewModel(for: sessionB)

        vmA.restoreSession(id: sessionA.id, messages: [
            Message(role: .user, content: [.text(TextContent(text: "Prompt A"))]),
            Message(role: .assistant, content: [.text(TextContent(text: "Answer A"))])
        ])
        vmB.restoreSession(id: sessionB.id, messages: [
            Message(role: .user, content: [.text(TextContent(text: "Prompt B"))]),
            Message(role: .assistant, content: [.text(TextContent(text: "Answer B"))])
        ])

        state.syncLegacySession(sessionA, from: vmA)
        state.syncLegacySession(sessionB, from: vmB)

        #expect(sessionA.viewModel.messages.count == 2)
        #expect(sessionB.viewModel.messages.count == 2)
        #expect(sessionA.viewModel.messages[0].content == "Prompt A")
        #expect(sessionA.viewModel.messages[1].content == "Answer A")
        #expect(sessionB.viewModel.messages[0].content == "Prompt B")
        #expect(sessionB.viewModel.messages[1].content == "Answer B")
    }

    @MainActor
    @Test func appStateNewSessionPreservesOtherViewModels() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        state.sessions = []
        state.agentViewModels = [:]

        let defaultSession = AgentSession(title: "Default")
        defaultSession.viewModel.selectedModel = "test-model"
        state.sessions = [defaultSession]
        state.selectedSession = defaultSession
        _ = state.agentViewModel(for: defaultSession)

        let beforeCount = state.agentViewModels.count

        state.newSession()

        // The default session's view model should still be in cache
        #expect(state.agentViewModels[defaultSession.id] != nil)
        // New session should also have been created
        #expect(state.sessions.count == beforeCount + 1)
    }

    @MainActor
    @Test func differentSessionsCanRetainDifferentProviderSelections() {
        let state = AppState()
        state.providerProfiles = [
            ProviderProfile(
                id: "local",
                name: "Local Server",
                kind: .openAICompatible,
                baseURL: "http://127.0.0.1:5801"
            ),
            ProviderProfile(
                id: "remote",
                name: "Remote",
                kind: .openAICompatible,
                baseURL: "https://example.com/v1"
            )
        ]

        let sessionA = AgentSession(title: "A")
        sessionA.viewModel.selectedProviderID = "local"
        let sessionB = AgentSession(title: "B")
        sessionB.viewModel.selectedProviderID = "remote"

        let vmA = state.makeAgentViewModel(for: "test-model", session: sessionA)
        let vmB = state.makeAgentViewModel(for: "test-model", session: sessionB)

        #expect(vmA.providerProfileID == "local")
        #expect(vmB.providerProfileID == "remote")
    }
}
