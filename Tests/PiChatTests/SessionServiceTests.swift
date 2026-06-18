import Foundation
@testable import PiChat
import Testing

@MainActor
struct SessionServiceTests {
    @Test func `manages sessions independently`() {
        let service = SessionService()
        let session = AgentSession(title: "Test")

        service.sessions = [session]
        service.selectSession(session)

        #expect(service.selectedSession?.id == session.id)
        #expect(service.sessions.count == 1)
        #expect(service.sessions.first?.title == "Test")
    }

    @Test func `select session updates selection`() {
        let service = SessionService()
        let s1 = AgentSession(title: "S1")
        let s2 = AgentSession(title: "S2")
        service.sessions = [s1, s2]

        service.selectSession(s2)
        #expect(service.selectedSession?.id == s2.id)

        service.selectSession(s1)
        #expect(service.selectedSession?.id == s1.id)
    }

    @Test func `delete session removes from array and falls back`() {
        let service = SessionService()
        let s1 = AgentSession(title: "S1")
        let s2 = AgentSession(title: "S2")
        service.sessions = [s1, s2]
        service.selectSession(s1)

        service.deleteSession(s1)

        #expect(!service.sessions.contains(where: { $0.id == s1.id }))
        #expect(service.sessions.count == 1)
        #expect(service.selectedSession?.id == s2.id)
    }

    @Test func `delete session clears agent view model`() {
        let service = SessionService()
        let s1 = AgentSession(title: "S1")
        service.sessions = [s1]
        service.agentViewModels[s1.id] = makeStubVM()

        service.deleteSession(s1)

        #expect(service.agentViewModels[s1.id] == nil)
    }

    @Test func `evict finished view model removes non selected session`() {
        let service = SessionService()
        let s1 = AgentSession(title: "S1")
        let s2 = AgentSession(title: "S2")
        service.sessions = [s1, s2]
        service.selectSession(s1)
        service.agentViewModels[s1.id] = makeStubVM()
        service.agentViewModels[s2.id] = makeStubVM()

        service.evictFinishedViewModel(for: s2.id)

        #expect(service.agentViewModels[s2.id] == nil)
        #expect(service.agentViewModels[s1.id] != nil)
    }

    @Test func `agent view model creates and caches via factory`() {
        let service = SessionService()
        let session = AgentSession(title: "Test")
        session.selectedModel = "test-model"
        service.sessions = [session]

        var factoryCallCount = 0
        service.makeViewModel = { s in
            factoryCallCount += 1
            let vm = makeStubVM()
            vm.restoreSession(id: s.id, messages: [])
            return vm
        }

        let vm = service.agentViewModel(for: session)
        #expect(factoryCallCount == 1)
        #expect(service.agentViewModels[session.id] === vm)

        let cached = service.agentViewModel(for: session)
        #expect(cached === vm)
        #expect(factoryCallCount == 1)
    }
}

@MainActor
private func makeStubVM() -> AgentViewModel {
    let provider = UITestProvider(modelID: "test-model")
    let agent = Agent(
        provider: provider,
        tools: ToolRegistry(tools: []),
        config: AgentConfig(systemPrompt: "", temperature: 0.7, maxTokens: 8192)
    )
    return AgentViewModel(
        agent: agent,
        systemPrompt: "",
        temperature: 0.7,
        maxTokens: 8192,
        providerProfileID: ""
    )
}
