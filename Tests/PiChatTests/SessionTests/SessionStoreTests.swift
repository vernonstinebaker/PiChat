import Foundation
@testable import PiChat
import Testing

struct JSONLSessionStoreTests {
    @Test func `persisted config properties`() {
        let config = PersistedSessionConfig(
            model: "gpt-4",
            provider: "openai",
            temperature: 0.7,
            maxTokens: 4096,
            thinkingEnabled: true
        )
        #expect(config.model == "gpt-4")
        #expect(config.provider == "openai")
        #expect(config.temperature == 0.7)
        #expect(config.maxTokens == 4096)
        #expect(config.thinkingEnabled == true)
    }

    @Test func `persisted session codable round trip`() throws {
        let original = PersistedSession(
            id: UUID(),
            title: "Test",
            messages: [
                Message(role: .user, content: [.text(TextContent(text: "Hello"))])
            ],
            config: PersistedSessionConfig(model: "m", provider: "p")
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(PersistedSession.self, from: data)
        #expect(original.id == decoded.id)
        #expect(original.title == decoded.title)
        #expect(original.messages.count == decoded.messages.count)
    }

    @Test func `jsonl store create and list`() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-jsonl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = JSONLSessionStore(directory: tmpDir)
        let listed = try await store.listSessions()
        #expect(listed.isEmpty)
    }

    @Test func `jsonl store write and read`() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-jsonl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = JSONLSessionStore(directory: tmpDir)
        let session = PersistedSession(
            id: UUID(),
            title: "My Session",
            messages: [
                Message(role: .user, content: [.text(TextContent(text: "Hi"))]),
                Message(role: .assistant, content: [.text(TextContent(text: "Hello"))])
            ],
            config: PersistedSessionConfig(model: "gpt-4", provider: "openai")
        )

        try await store.writeSession(session)

        let loaded = try await store.readSession(id: session.id)
        #expect(loaded != nil)
        #expect(loaded?.title == "My Session")
        #expect(loaded?.messages.count == 2)
    }

    @Test func `jsonl store list after write`() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-jsonl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = JSONLSessionStore(directory: tmpDir)
        let session = PersistedSession(
            id: UUID(),
            title: "Test List",
            messages: [
                Message(role: .user, content: [.text(TextContent(text: "A"))])
            ],
            config: PersistedSessionConfig(model: "m", provider: "p")
        )

        try await store.writeSession(session)
        let list = try await store.listSessions()
        #expect(list.count == 1)
        #expect(list[0].title == "Test List")
    }

    @Test func `jsonl store delete`() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-jsonl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = JSONLSessionStore(directory: tmpDir)
        let session = PersistedSession(
            id: UUID(),
            title: "To Delete",
            messages: [],
            config: PersistedSessionConfig(model: "m", provider: "p")
        )

        try await store.writeSession(session)
        try await store.deleteSession(id: session.id)

        let loaded = try await store.readSession(id: session.id)
        #expect(loaded == nil)
    }

    @Test func `jsonl store overwrite`() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-jsonl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = JSONLSessionStore(directory: tmpDir)
        let id = UUID()
        let first = PersistedSession(
            id: id, title: "First",
            messages: [],
            config: PersistedSessionConfig(model: "m", provider: "p")
        )
        try await store.writeSession(first)

        let second = PersistedSession(
            id: id, title: "Second",
            messages: [],
            config: PersistedSessionConfig(model: "m", provider: "p")
        )
        try await store.writeSession(second)

        let loaded = try await store.readSession(id: id)
        #expect(loaded?.title == "Second")
    }
}
