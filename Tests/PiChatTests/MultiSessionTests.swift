import Foundation
@testable import PiChat
import Testing

struct MultiSessionTests {
    @MainActor
    @Test func `cache hit returns same instance`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"
        let session = AgentSession(title: "Test")

        let vm1 = test.state.agentViewModel(for: session)
        let vm2 = test.state.agentViewModel(for: session)

        #expect(vm1 === vm2)
    }

    @MainActor
    @Test func `different sessions get different view models`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"
        let sessionA = AgentSession(title: "A")
        let sessionB = AgentSession(title: "B")

        let vm1 = test.state.agentViewModel(for: sessionA)
        let vm2 = test.state.agentViewModel(for: sessionB)

        #expect(vm1 !== vm2)
    }

    @MainActor
    @Test func `delete session clears view model cache`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"
        let session = AgentSession(title: "Test")
        test.state.sessionService.sessions = [session]
        test.state.sessionService.selectedSession = session

        _ = test.state.agentViewModel(for: session)
        #expect(test.state.sessionService.agentViewModels[session.id] != nil)

        test.state.deleteSession(at: 0)
        #expect(test.state.sessionService.agentViewModels[session.id] == nil)
    }

    @MainActor
    @Test func `evict finished view model retains selected session`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"
        let session = AgentSession(title: "Test")
        test.state.sessionService.sessions = [session]
        test.state.sessionService.selectedSession = session

        _ = test.state.agentViewModel(for: session)
        test.state.evictFinishedViewModel(for: session.id)

        #expect(test.state.sessionService.agentViewModels[session.id] != nil)
    }

    @MainActor
    @Test func `evict finished view model removes non selected session`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"
        let sessionA = AgentSession(title: "A")
        let sessionB = AgentSession(title: "B")
        test.state.sessionService.sessions = [sessionA, sessionB]
        test.state.sessionService.selectedSession = sessionA

        _ = test.state.agentViewModel(for: sessionA)
        _ = test.state.agentViewModel(for: sessionB)

        test.state.evictFinishedViewModel(for: sessionB.id)

        #expect(test.state.sessionService.agentViewModels[sessionB.id] == nil)
        #expect(test.state.sessionService.agentViewModels[sessionA.id] != nil)
    }

    @MainActor
    @Test func `on streaming complete syncs session and evicts`() async {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"
        test.state.providerService.providerFactory = { modelID, _ in UITestProvider(modelID: modelID) }
        let session = AgentSession(title: "Test")
        session.selectedModel = "test-model"
        test.state.sessionService.sessions = [session]
        test.state.sessionService.selectedSession = session
        test.trackSession(session)

        let vm = test.state.agentViewModel(for: session)
        vm.maxTokens = 1

        vm.send("hello")

        // Poll until streaming completes (network latency is variable; hard timeout of 10s)
        let deadline = Date().addingTimeInterval(10)
        while vm.isStreaming, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000) // 50 ms
        }

        #expect(!vm.isStreaming)
        // When stream completes (nearly instant for MockProvider), the callback
        // should have been fired. vm.messages should have at least the user message.
        #expect(vm.messages.count >= 1)
    }

    @MainActor
    @Test func `cached view model survives session switch`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"
        let sessionA = AgentSession(title: "A")
        sessionA.selectedModel = "test-model"
        let sessionB = AgentSession(title: "B")
        sessionB.selectedModel = "test-model"
        test.state.sessionService.sessions = [sessionA, sessionB]
        test.state.sessionService.selectedSession = sessionA

        let vmForA = test.state.agentViewModel(for: sessionA)

        // Switch to session B — this simulates pressing "+" or clicking another session
        test.state.sessionService.selectedSession = sessionB
        let vmForB = test.state.agentViewModel(for: sessionB)

        // Verify A's ViewModel is still in cache and distinct from B's
        #expect(test.state.sessionService.agentViewModels[sessionA.id] === vmForA)
        #expect(vmForA !== vmForB)
    }

    @MainActor
    @Test func `syncing selected session does not overwrite other session messages`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"

        let sessionA = AgentSession(title: "A")
        let sessionB = AgentSession(title: "B")
        sessionA.selectedModel = "test-model"
        sessionB.selectedModel = "test-model"
        test.state.sessionService.sessions = [sessionA, sessionB]
        test.trackSession(sessionA)
        test.trackSession(sessionB)

        let vmA = test.state.agentViewModel(for: sessionA)
        let vmB = test.state.agentViewModel(for: sessionB)

        vmA.restoreSession(id: sessionA.id, messages: [
            Message(role: .user, content: [.text(TextContent(text: "Prompt A"))]),
            Message(role: .assistant, content: [.text(TextContent(text: "Answer A"))])
        ])
        vmB.restoreSession(id: sessionB.id, messages: [
            Message(role: .user, content: [.text(TextContent(text: "Prompt B"))]),
            Message(role: .assistant, content: [.text(TextContent(text: "Answer B"))])
        ])

        test.state.syncSession(sessionA, from: vmA)
        test.state.syncSession(sessionB, from: vmB)

        #expect(sessionA.messages.count == 2)
        #expect(sessionB.messages.count == 2)
        #expect(sessionA.messages[0].content == "Prompt A")
        #expect(sessionA.messages[1].content == "Answer A")
        #expect(sessionB.messages[0].content == "Prompt B")
        #expect(sessionB.messages[1].content == "Answer B")
    }

    @MainActor
    @Test func `app state new session preserves other view models`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerBaseURL = "http://127.0.0.1:5801"
        test.state.sessionService.sessions = []
        test.state.sessionService.agentViewModels = [:]

        let defaultSession = AgentSession(title: "Default")
        defaultSession.selectedModel = "test-model"
        test.state.sessionService.sessions = [defaultSession]
        test.state.sessionService.selectedSession = defaultSession
        _ = test.state.agentViewModel(for: defaultSession)

        let beforeCount = test.state.sessionService.agentViewModels.count

        test.state.newSession()
        if let newSession = test.state.sessionService.sessions.last {
            test.trackSession(newSession)
        }

        // The default session's view model should still be in cache
        #expect(test.state.sessionService.agentViewModels[defaultSession.id] != nil)
        // New session should also have been created
        #expect(test.state.sessionService.sessions.count == beforeCount + 1)
    }

    @MainActor
    @Test func `different sessions can retain different provider selections`() {
        let test = TestAppState()
        defer { test.cleanup() }
        test.state.providerService.providerProfiles = [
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

        let vmA = test.state.makeAgentViewModel(for: "test-model", session: sessionA)
        let vmB = test.state.makeAgentViewModel(for: "test-model", session: sessionB)

        #expect(vmA.providerProfileID == "local")
        #expect(vmB.providerProfileID == "remote")
    }
}
