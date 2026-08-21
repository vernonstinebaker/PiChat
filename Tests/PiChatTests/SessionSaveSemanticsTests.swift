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
        let savedFile = try #require(test.state.sessionDirectory?
            .appendingPathComponent("\(session.id.uuidString).json"))
        #expect(FileManager.default.fileExists(atPath: savedFile.path))

        let loaded = SessionStore.load(session.id, directory: test.state.sessionDirectory)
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
        let loaded = SessionStore.load(session.id, directory: test.state.sessionDirectory)
        #expect(loaded?.messages.count == 20)
        #expect(loaded?.messages.last?.content == "msg 20")
    }

    @Test func `save session preserves message ids and image attachments`() throws {
        let test = TestAppState()
        defer { test.cleanup() }
        let session = AgentSession(title: "Image Save")
        session.selectedModel = "test-model"
        test.trackSession(session)

        let messageID = UUID()
        let imageData = Data([0x89, 0x50, 0x4E, 0x47])
        let vm = makeViewModel()
        vm.restoreSession(id: session.id, messages: [
            Message(
                id: messageID,
                role: .user,
                content: [
                    .text(TextContent(text: "Describe this")),
                    .image(ImageContent(data: imageData.base64EncodedString(), mimeType: "image/png"))
                ]
            )
        ])

        test.state.syncSession(session, from: vm)
        let loaded = try #require(SessionStore.load(session.id, directory: test.state.sessionDirectory))
        #expect(loaded.messages.first?.id == messageID)
        #expect(loaded.messages.first?.images?.first?.data == imageData)

        let restored = AgentSession(id: session.id, title: "Restored")
        restored.restore(from: loaded)
        #expect(restored.messages.first?.id == messageID)
        #expect(restored.messages.first?.images?.first?.data == imageData)
    }

    @Test func `rename session persists updated title`() throws {
        let test = TestAppState()
        defer { test.cleanup() }
        let session = AgentSession(title: "Original")
        test.trackSession(session)
        test.state.sessionService.sessions = [session]
        test.state.saveSession(session)

        test.state.renameSession(session, to: "Renamed")

        let loaded = try #require(SessionStore.load(session.id, directory: test.state.sessionDirectory))
        #expect(session.title == "Renamed")
        #expect(loaded.title == "Renamed")
    }

    @Test func `delete sessions removes selected offsets by stable identity`() {
        let test = TestAppState()
        defer { test.cleanup() }
        let first = AgentSession(title: "First")
        let second = AgentSession(title: "Second")
        let third = AgentSession(title: "Third")
        for session in [first, second, third] {
            test.trackSession(session)
            test.state.saveSession(session)
        }
        test.state.sessionService.sessions = [first, second, third]
        test.state.sessionService.selectedSession = first

        test.state.deleteSessions(at: IndexSet([0, 1]))

        #expect(test.state.sessionService.sessions.map(\.id) == [third.id])
        #expect(test.state.sessionService.selectedSession?.id == third.id)
        #expect(SessionStore.load(first.id, directory: test.state.sessionDirectory) == nil)
        #expect(SessionStore.load(second.id, directory: test.state.sessionDirectory) == nil)
        #expect(SessionStore.load(third.id, directory: test.state.sessionDirectory) != nil)
    }
}
