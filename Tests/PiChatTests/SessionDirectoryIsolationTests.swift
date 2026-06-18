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
        defer {
            SessionStore.directoryOverride = nil
            cleanup(dir)
        }

        SessionStore.directoryOverride = dir

        let session = AgentSession(title: "Override Test")
        session.selectedModel = "test-model"
        SessionStore.save(session.snapshot())

        let savedFile = dir.appendingPathComponent("\(session.id.uuidString).json")
        #expect(FileManager.default.fileExists(atPath: savedFile.path))

        SessionStore.delete(session.id)
        #expect(!FileManager.default.fileExists(atPath: savedFile.path))
    }

    @Test func `session store list uses override`() {
        let dir = makeTmpDir()
        defer {
            SessionStore.directoryOverride = nil
            cleanup(dir)
        }

        SessionStore.directoryOverride = dir

        let session = AgentSession(title: "List Test")
        SessionStore.save(session.snapshot())

        let manifests = SessionStore.listSessions()
        let ids = manifests.map(\.id)
        #expect(ids.contains(session.id))

        SessionStore.delete(session.id)
    }

    @Test func `app state session persistence dir uses override`() {
        let test = TestAppState()
        defer { test.cleanup() }

        let expected = SessionStore.directoryOverride
        #expect(expected != nil)

        let resolved = test.state.sessionPersistenceDir()
        #expect(resolved.path == expected?.path)
    }

    @Test func `persistence IO session dir uses override`() async throws {
        let dir = makeTmpDir()
        defer {
            SessionStore.directoryOverride = nil
            cleanup(dir)
        }

        SessionStore.directoryOverride = dir

        let io = PersistenceIO()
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
        try? await io.saveSessionData(data)
        let savedFile = dir.appendingPathComponent("\(data.id).json")
        #expect(FileManager.default.fileExists(atPath: savedFile.path))
        try? await io.deleteSessionFile(id: try #require(UUID(uuidString: data.id)))
    }

    @Test func `app state cleans up override`() {
        let test = TestAppState()
        let testDir = SessionStore.directoryOverride
        #expect(testDir != nil)
        #expect(testDir?.path.contains("pichat-test-") == true)

        test.cleanup()
        #expect(SessionStore.directoryOverride == nil)
    }
}
