import Foundation
@testable import PiChat
import Testing

@Suite("Session directory isolation")
@MainActor
struct SessionDirectoryIsolationTests {
    private func makeTmpDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pichat-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func cleanup(_ dir: URL) {
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func `session store honours directory override`() {
        let dir = makeTmpDir()
        defer { cleanup(dir) }

        SessionStore.withDirectoryOverride(dir) {
            let session = AgentSession(title: "Override Test")
            session.selectedModel = "test-model"
            SessionStore.save(session.snapshot())

            let savedFile = dir.appendingPathComponent("\(session.id.uuidString).json")
            #expect(FileManager.default.fileExists(atPath: savedFile.path))

            SessionStore.delete(session.id)
            #expect(!FileManager.default.fileExists(atPath: savedFile.path))
        }
    }

    @Test func `session store list uses override`() {
        let dir = makeTmpDir()
        defer { cleanup(dir) }

        SessionStore.withDirectoryOverride(dir) {
            let session = AgentSession(title: "List Test")
            SessionStore.save(session.snapshot())

            let manifests = SessionStore.listSessions()
            let ids = manifests.map(\.id)
            #expect(ids.contains(session.id))

            SessionStore.delete(session.id)
        }
    }

    @Test func `app state session persistence uses injected directory`() throws {
        let test = TestAppState()
        defer { test.cleanup() }

        let dir = try #require(test.state.sessionDirectory)
        #expect(dir.path.contains("pichat-test-") == true)

        let session = AgentSession(title: "Injected Dir Test")
        test.state.saveSession(session)
        let savedFile = dir.appendingPathComponent("\(session.id.uuidString).json")
        #expect(FileManager.default.fileExists(atPath: savedFile.path))
    }

    @Test func `persistence IO session dir uses override`() throws {
        let dir = makeTmpDir()
        defer { cleanup(dir) }

        let data = SessionData(
            id: UUID().uuidString,
            title: "PIOT Test",
            createdAt: 0,
            updatedAt: 0,
            messages: [],
            selectedModel: "test",
            selectedProviderID: "",
            thinkingEnabled: false,
            temperature: 0.7,
            maxTokens: 8192
        )
        try SessionStore.withDirectoryOverride(dir) {
            try SessionStore.saveSync(data)
            let savedFile = dir.appendingPathComponent("\(data.id).json")
            #expect(FileManager.default.fileExists(atPath: savedFile.path))
            try SessionStore.delete(#require(UUID(uuidString: data.id)))
        }
    }

    @Test func `app state cleanup removes its session directory`() {
        let test = TestAppState()
        let dir = test.sessionDir
        #expect(FileManager.default.fileExists(atPath: dir.path))

        test.cleanup()
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }
}
