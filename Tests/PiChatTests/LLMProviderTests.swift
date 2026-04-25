import Foundation
import Testing
@testable import PIChat

struct LLMProviderTests {
    @Test
    func testChatStreamChunkInitialization() {
        let chunk = ChatStreamChunk(
            deltaContent: "Hello",
            finishReason: "stop"
        )
        #expect(chunk.deltaContent == "Hello")
        #expect(chunk.finishReason == "stop")
        #expect(chunk.deltaReasoning == nil)
    }

    @Test
    func testChatMessageEncoding() throws {
        let message = ChatMessage(role: "user", content: "Hello, world!")
        let data = try JSONEncoder().encode(message)
        let decoded = try JSONDecoder().decode(ChatMessage.self, from: data)
        #expect(decoded.role == "user")
        #expect(decoded.content == "Hello, world!")
    }

    @Test
    func testToolDefinitionRoundTrip() throws {
        let def = ToolDefinition(
            name: "read",
            description: "Read a file",
            inputSchema: [
                "type": .string("object"),
                "properties": .object([
                    "filePath": .object([
                        "type": .string("string")
                    ])
                ])
            ]
        )
        let data = try JSONEncoder().encode(def)
        let decoded = try JSONDecoder().decode(ToolDefinition.self, from: data)
        #expect(decoded.name == "read")
        #expect(decoded.description == "Read a file")
    }

    @Test @MainActor
    func testAgentSessionAppendsMessages() {
        let session = AgentSession()
        session.appendUserMessage("Hello")
        #expect(session.messages.count == 1)
        #expect(session.messages[0].role == "user")
    }

    @Test @MainActor
    func testAppStateCreatesDefaultSession() {
        let state = AppState()
        #expect(state.sessions.count == 1)
        #expect(state.selectedSession != nil)
    }

    @Test
    func testToolRegistryDefinitions() {
        let tools: [any Tool] = [ReadTool(), WriteTool()]
        let registry = ToolRegistry(tools: tools)
        let defs = registry.definitions()
        #expect(defs.count == 2)
        #expect(defs.contains { $0.name == "read" })
        #expect(defs.contains { $0.name == "write" })
    }
}
