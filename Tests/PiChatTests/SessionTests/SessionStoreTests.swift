import Foundation
@testable import PiChat
import Testing

@Suite(.serialized)
struct DiskSessionStoreTests {
    private func tmpDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("session-store-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func `write and read round trip`() throws {
        let dir = tmpDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        let data = SessionData(
            id: id.uuidString,
            title: "My Session",
            createdAt: 1,
            updatedAt: 2,
            messages: [MessageData(from: ChatMessage(id: id, role: "user", content: "Hi"))],
            selectedModel: "m",
            selectedProviderID: "p",
            thinkingEnabled: false,
            temperature: 1.5,
            maxTokens: 4096,
            systemPrompt: "Be brief."
        )
        try SessionStore.withDirectoryOverride(dir) {
            try SessionStore.saveSync(data)
            let loaded = SessionStore.load(id)
            #expect(loaded?.title == "My Session")
            #expect(loaded?.messages.count == 1)
            #expect(loaded?.messages.first?.id == id)
            #expect(loaded?.temperature == 1.5)
            #expect(loaded?.maxTokens == 4096)
            #expect(loaded?.systemPrompt == "Be brief.")
            #expect(loaded?.selectedProviderID == "p")
        }
    }

    @Test func `old files without systemPrompt default`() throws {
        let json = """
        {"id":"00000000-0000-0000-0000-000000000001","title":"Old","createdAt":0,"updatedAt":0,"messages":[],"selectedModel":"m","thinkingEnabled":false,"temperature":0.7,"maxTokens":8192}
        """
        let decoded = try JSONDecoder().decode(SessionData.self, from: Data(json.utf8))
        #expect(decoded.systemPrompt == "You are a helpful assistant.")
    }

    @Test func `quarantine moves unreadable files`() throws {
        let dir = tmpDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try SessionStore.withDirectoryOverride(dir) {
            let badID = UUID()
            let badURL = dir.appendingPathComponent("\(badID.uuidString).json")
            try Data("{not json".utf8).write(to: badURL)
            SessionStore.quarantineCorrupt(url: badURL)
            #expect(!FileManager.default.fileExists(atPath: badURL.path))
            let dest = dir.appendingPathComponent("Corrupt").appendingPathComponent(badURL.lastPathComponent)
            #expect(FileManager.default.fileExists(atPath: dest.path))
        }
    }

    @Test func `removing a saved session leaves no file`() throws {
        let dir = tmpDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        try SessionStore.withDirectoryOverride(dir) {
            try SessionStore.saveSync(SessionData(
                id: id.uuidString,
                title: "To Delete",
                createdAt: 0,
                updatedAt: 0,
                messages: [],
                selectedModel: "m",
                thinkingEnabled: false,
                temperature: 0.7,
                maxTokens: 8192
            ))
            SessionStore.delete(id)
            #expect(SessionStore.load(id) == nil)
        }
    }
}

@MainActor
struct AgentSessionRestoreTests {
    @Test func `restore replaces messages`() {
        let session = AgentSession(title: "S")
        session.messages = [ChatMessage(role: "user", content: "old")]
        let data = SessionData(
            id: session.id.uuidString,
            title: "S",
            createdAt: 0,
            updatedAt: 0,
            messages: [MessageData(from: ChatMessage(role: "user", content: "new"))],
            selectedModel: "m",
            thinkingEnabled: false,
            temperature: 0.2,
            maxTokens: 100,
            systemPrompt: "prompt"
        )
        session.restore(from: data)
        #expect(session.messages.count == 1)
        #expect(session.messages[0].content == "new")
        #expect(session.systemPrompt == "prompt")
        #expect(session.temperature == 0.2)
    }
}
