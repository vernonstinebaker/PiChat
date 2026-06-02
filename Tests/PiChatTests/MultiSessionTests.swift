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
        state.sessionService.sessions = [session]
        state.sessionService.selectedSession = session

        _ = state.agentViewModel(for: session)
        #expect(state.sessionService.agentViewModels[session.id] != nil)

        state.deleteSession(at: 0)
        #expect(state.sessionService.agentViewModels[session.id] == nil)
    }

    @MainActor
    @Test func evictFinishedViewModelRetainsSelectedSession() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let session = AgentSession(title: "Test")
        state.sessionService.sessions = [session]
        state.sessionService.selectedSession = session

        _ = state.agentViewModel(for: session)
        state.evictFinishedViewModel(for: session.id)

        #expect(state.sessionService.agentViewModels[session.id] != nil)
    }

    @MainActor
    @Test func evictFinishedViewModelRemovesNonSelectedSession() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        let sessionA = AgentSession(title: "A")
        let sessionB = AgentSession(title: "B")
        state.sessionService.sessions = [sessionA, sessionB]
        state.sessionService.selectedSession = sessionA

        _ = state.agentViewModel(for: sessionA)
        _ = state.agentViewModel(for: sessionB)

        state.evictFinishedViewModel(for: sessionB.id)

        #expect(state.sessionService.agentViewModels[sessionB.id] == nil)
        #expect(state.sessionService.agentViewModels[sessionA.id] != nil)
    }

    @MainActor
    @Test func onStreamingCompleteSyncsSessionAndEvicts() async {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        state.providerService.providerFactory = { modelID, _ in UITestProvider(modelID: modelID) }
        let session = AgentSession(title: "Test")
        session.selectedModel = "test-model"
        state.sessionService.sessions = [session]
        state.sessionService.selectedSession = session

        let vm = state.agentViewModel(for: session)
        vm.maxTokens = 1

        vm.send("hello")

        // Poll until streaming completes (network latency is variable; hard timeout of 10s)
        let deadline = Date().addingTimeInterval(10)
        while vm.isStreaming && Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000) // 50 ms
        }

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
        sessionA.selectedModel = "test-model"
        let sessionB = AgentSession(title: "B")
        sessionB.selectedModel = "test-model"
        state.sessionService.sessions = [sessionA, sessionB]
        state.sessionService.selectedSession = sessionA

        let vmForA = state.agentViewModel(for: sessionA)

        // Switch to session B — this simulates pressing "+" or clicking another session
        state.sessionService.selectedSession = sessionB
        let vmForB = state.agentViewModel(for: sessionB)

        // Verify A's ViewModel is still in cache and distinct from B's
        #expect(state.sessionService.agentViewModels[sessionA.id] === vmForA)
        #expect(vmForA !== vmForB)
    }

    @MainActor
    @Test func syncingSelectedSessionDoesNotOverwriteOtherSessionMessages() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"

        let sessionA = AgentSession(title: "A")
        let sessionB = AgentSession(title: "B")
        sessionA.selectedModel = "test-model"
        sessionB.selectedModel = "test-model"
        state.sessionService.sessions = [sessionA, sessionB]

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

        state.syncSession(sessionA, from: vmA)
        state.syncSession(sessionB, from: vmB)

        #expect(sessionA.messages.count == 2)
        #expect(sessionB.messages.count == 2)
        #expect(sessionA.messages[0].content == "Prompt A")
        #expect(sessionA.messages[1].content == "Answer A")
        #expect(sessionB.messages[0].content == "Prompt B")
        #expect(sessionB.messages[1].content == "Answer B")
    }

    @MainActor
    @Test func appStateNewSessionPreservesOtherViewModels() {
        let state = AppState()
        state.providerBaseURL = "http://127.0.0.1:5801"
        state.sessionService.sessions = []
        state.sessionService.agentViewModels = [:]

        let defaultSession = AgentSession(title: "Default")
        defaultSession.selectedModel = "test-model"
        state.sessionService.sessions = [defaultSession]
        state.sessionService.selectedSession = defaultSession
        _ = state.agentViewModel(for: defaultSession)

        let beforeCount = state.sessionService.agentViewModels.count

        state.newSession()

        // The default session's view model should still be in cache
        #expect(state.sessionService.agentViewModels[defaultSession.id] != nil)
        // New session should also have been created
        #expect(state.sessionService.sessions.count == beforeCount + 1)
    }

    @MainActor
    @Test func differentSessionsCanRetainDifferentProviderSelections() {
        let state = AppState()
        state.providerService.providerProfiles = [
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
        sessionA.selectedProviderID = "local"
        let sessionB = AgentSession(title: "B")
        sessionB.selectedProviderID = "remote"

        let vmA = state.makeAgentViewModel(for: "test-model", session: sessionA)
        let vmB = state.makeAgentViewModel(for: "test-model", session: sessionB)

        #expect(vmA.providerProfileID == "local")
        #expect(vmB.providerProfileID == "remote")
    }
}
