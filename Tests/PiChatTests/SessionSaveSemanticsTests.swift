import Foundation
@testable import PiChat
import Testing

@Suite("Session save semantics")
@MainActor
struct SessionSaveSemanticsTests {
    private func makeViewModel() -> AgentViewModel {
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

    @Test func `save session writes file synchronously`() throws {
        let test = TestAppState()
        defer { test.cleanup() }
        let session = AgentSession(title: "Sync Save Test")
        session.selectedModel = "test-model"
        test.trackSession(session)

        let vm = makeViewModel()
        vm.restoreSession(id: session.id, messages: [
            Message(role: .user, content: [.text(TextContent(text: "Hello"))])
        ])
        test.state.syncSession(session, from: vm)

        // The save should complete before syncSession returns (serial queue)
        let savedFile = try #require(SessionStore.directoryOverride?
            .appendingPathComponent("\(session.id.uuidString).json"))
        #expect(FileManager.default.fileExists(atPath: savedFile.path))

        let loaded = SessionStore.load(session.id)
        #expect(loaded?.messages.count == 1)
        #expect(loaded?.messages.first?.content == "Hello")
    }

    @Test func `rapid saves preserve final state`() {
        let test = TestAppState()
        defer { test.cleanup() }
        let session = AgentSession(title: "Rapid Saves")
        session.selectedModel = "test-model"
        test.trackSession(session)

        let vm = makeViewModel()
        vm.restoreSession(id: session.id, messages: [])
        test.state.syncSession(session, from: vm)

        // Fire 20 rapid saves with increasing message counts
        for i in 1 ... 20 {
            vm.restoreSession(id: session.id, messages: (1 ... i).map { j in
                Message(role: .user, content: [.text(TextContent(text: "msg \(j)"))])
            })
            test.state.syncSession(session, from: vm)
        }

        // The last save (20 messages) must be the one that lands on disk
        let loaded = SessionStore.load(session.id)
        #expect(loaded?.messages.count == 20)
        #expect(loaded?.messages.last?.content == "msg 20")
    }
}
