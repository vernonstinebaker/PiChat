import Foundation
import Testing
import PIChat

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
        for manifest in SessionStore.listSessions() {
            SessionStore.delete(manifest.id)
        }
        let state = AppState()
        #expect(state.sessions.count >= 1)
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

    @Test @MainActor
    func testEstimatedTokens() {
        let vm = ChatViewModel()
        vm.maxTokens = 8192
        vm.systemPrompt = ""
        vm.messages = [
            ChatMessage(role: "user", content: String(repeating: "a", count: 400)),
            ChatMessage(role: "assistant", content: String(repeating: "b", count: 800))
        ]
        #expect(vm.estimatedTokens == 300)
        #expect(!vm.needsCompaction)
    }

    @Test @MainActor
    func testCompact() {
        let vm = ChatViewModel()
        vm.maxTokens = 100
        vm.messages = [
            ChatMessage(role: "user", content: String(repeating: "a", count: 400)),
            ChatMessage(role: "assistant", content: String(repeating: "b", count: 400)),
            ChatMessage(role: "user", content: String(repeating: "c", count: 400)),
            ChatMessage(role: "assistant", content: String(repeating: "d", count: 400)),
            ChatMessage(role: "user", content: String(repeating: "e", count: 400))
        ]
        #expect(vm.needsCompaction)
        let before = vm.messages.count
        vm.compact()
        #expect(vm.messages.count < before)
    }

    @Test @MainActor
    func testRetry() {
        let vm = ChatViewModel()
        vm.lastInputText = "hello"
        vm.messages = [
            ChatMessage(role: "user", content: "hello"),
            ChatMessage(role: "assistant", content: "Error: something went wrong")
        ]
        vm.lastError = "something went wrong"
        vm.retry()
        #expect(vm.messages.count == 1)
        #expect(vm.lastError == nil)
        #expect(vm.inputText == "hello")
    }
}

struct SessionStoreTests {
    @Test @MainActor
    func testSaveAndLoadRoundtrip() {
        let session = AgentSession(title: "Test Session")
        session.viewModel.selectedModel = "test-model"
        session.viewModel.messages = [
            ChatMessage(role: "user", content: "Hello"),
            ChatMessage(role: "assistant", content: "Hi there!")
        ]

        let snapshot = session.snapshot()
        SessionStore.save(snapshot)

        guard let loaded = SessionStore.load(session.id) else {
            #expect(Bool(false), "Failed to load session")
            return
        }

        #expect(loaded.title == "Test Session")
        #expect(loaded.selectedModel == "test-model")
        #expect(loaded.messages.count == 2)
        #expect(loaded.messages[0].role == "user")
        #expect(loaded.messages[1].content == "Hi there!")
    }
}

struct ToolCallParserTests {
    @Test
    func testExtractSingleToolCall() {
        let text = """
        Let me read the file for you.
        <tool_call>
        {"name": "read", "filePath": "/tmp/test.txt"}
        </tool_call>
        """
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls[0].name == "read")
    }

    @Test
    func testExtractMultipleToolCalls() {
        let text = """
        <tool_call>
        {"name": "read", "filePath": "/tmp/a.txt"}
        </tool_call>
        <tool_call>
        {"name": "write", "arguments": {"filePath": "/tmp/b.txt", "content": "hello"}}
        </tool_call>
        """
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 2)
        #expect(calls[0].name == "read")
        #expect(calls[1].name == "write")
    }

    @Test
    func testStripToolCalls() {
        let text = """
        Here is my response
        <tool_call>
        {"name": "read", "filePath": "/x"}
        </tool_call>
        That should do it.
        """
        let stripped = ToolCallParser.stripToolCalls(from: text)
        #expect(!stripped.contains("<tool_call>"))
        #expect(stripped.contains("Here is my response"))
        #expect(stripped.contains("That should do it."))
    }

    @Test
    func testNoToolCalls() {
        let text = "Plain response with no tool calls at all."
        #expect(ToolCallParser.extract(from: text).isEmpty)
        #expect(ToolCallParser.stripToolCalls(from: text) == text)
    }

    @Test
    func testBuildToolPrompt() {
        let tools: [ToolDefinition] = [
            .init(name: "read", description: "Read a file"),
            .init(name: "write", description: "Write a file")
        ]
        let prompt = ToolCallParser.buildToolPrompt(tools: tools)
        #expect(prompt.contains("read"))
        #expect(prompt.contains("write"))
        #expect(prompt.contains("<tool_call>"))
    }
}
