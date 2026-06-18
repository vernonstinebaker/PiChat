import Foundation
@testable import PiChat
import Testing

struct ExtensionTests {
    @Test func `extension provides tools`() {
        let ext = MockExtension(id: "test-ext", name: "Test")
        #expect(ext.id == "test-ext")
        #expect(ext.name == "Test")
        #expect(ext.tools.isEmpty)
    }

    @Test func `manager register provides events`() async throws {
        let manager = ExtensionManager()
        let ext = MockExtension(id: "e1", name: "Ext1")
        await manager.register(ext)
        let result = try await manager.dispatchEvent(.agentStart(sessionID: "s1"))
        #expect(result != nil)
    }

    @Test func `manager dispatch to all extensions`() async throws {
        let manager = ExtensionManager()
        let ext1 = MockExtension(id: "e1", name: "Ext1")
        let ext2 = MockExtension(id: "e2", name: "Ext2")
        await manager.register(ext1)
        await manager.register(ext2)
        let result = try await manager.dispatchEvent(.agentStart(sessionID: "test"))
        #expect(result != nil)
    }

    @Test func `manager dispatch context event`() async throws {
        let manager = ExtensionManager()
        let ext = MockExtension(id: "ctx", name: "Context")
        await manager.register(ext)
        let messages = [Message(role: .user, content: [.text(TextContent(text: "Hi"))])]
        let result = try await manager.dispatchEvent(.context(messages))
        #expect(result != nil)
    }

    @Test func `extension event enum cases`() {
        let events: [ExtensionEvent] = [
            .agentStart(sessionID: "s1"),
            .agentEnd,
            .turnStart,
            .turnEnd,
            .context([]),
            .beforeToolCall(toolCall: .init(id: "c1", name: "test", argumentsJSON: "{}")),
            .afterToolCall(toolCall: .init(id: "c1", name: "test", argumentsJSON: "{}"), result: "ok")
        ]
        #expect(events.count == 7)
    }
}

// MARK: - Mock Extension

private struct MockExtension: Extension {
    let id: String
    let name: String
    let tools: [any Tool] = []

    func handleEvent(_ event: ExtensionEvent) async -> ExtensionResponse? {
        switch event {
        case .context:
            .modifiedMessages([])
        case .agentStart:
            ExtensionResponse.none
        case .agentEnd:
            ExtensionResponse.none
        default:
            ExtensionResponse.none
        }
    }
}
