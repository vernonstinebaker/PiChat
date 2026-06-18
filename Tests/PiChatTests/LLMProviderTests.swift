import Foundation
@testable import PiChat
import Testing

struct LLMProviderTests {
    @Test
    func `chat message encoding`() throws {
        let message = ChatMessage(role: "user", content: "Hello, world!")
        let data = try JSONEncoder().encode(message)
        let decoded = try JSONDecoder().decode(ChatMessage.self, from: data)
        #expect(decoded.role == "user")
        #expect(decoded.content == "Hello, world!")
    }

    @Test
    func `tool definition round trip`() throws {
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
    func `agent session appends messages`() {
        let session = AgentSession()
        session.appendUserMessage("Hello")
        #expect(session.messages.count == 1)
        #expect(session.messages[0].role == "user")
    }

    @Test @MainActor
    func `app state creates default session`() {
        let test = TestAppState()
        defer { test.cleanup() }
        #expect(test.state.sessionService.sessions.count >= 1)
        #expect(test.state.sessionService.selectedSession != nil)
    }

    @Test
    func `tool registry definitions`() {
        let tools: [any Tool] = [ReadTool(), WriteTool()]
        let registry = ToolRegistry(tools: tools)
        let defs = registry.definitions()
        #expect(defs.count == 2)
        #expect(defs.contains { $0.name == "read" })
        #expect(defs.contains { $0.name == "write" })
    }
}

struct SessionStoreTests {
    @Test @MainActor
    func `save and load roundtrip`() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pichat-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        SessionStore.directoryOverride = dir
        defer {
            SessionStore.directoryOverride = nil
            try? FileManager.default.removeItem(at: dir)
        }

        let session = AgentSession(title: "Test Session")
        session.selectedModel = "test-model"
        session.selectedProviderID = "remote"
        session.messages = [
            ChatMessage(role: "user", content: "Hello"),
            ChatMessage(role: "assistant", content: "Hi there!")
        ]

        let snapshot = session.snapshot()
        SessionStore.save(snapshot)

        defer { SessionStore.delete(session.id) }

        guard let loaded = SessionStore.load(session.id) else {
            #expect(Bool(false), "Failed to load session")
            return
        }

        #expect(loaded.title == "Test Session")
        #expect(loaded.selectedModel == "test-model")
        #expect(loaded.selectedProviderID == "remote")
        #expect(loaded.messages.count == 2)
        #expect(loaded.messages[0].role == "user")
        #expect(loaded.messages[1].content == "Hi there!")
    }
}

struct ToolCallParserTests {
    @Test
    func `extract single tool call`() {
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
    func `extract multiple tool calls`() {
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
    func `strip tool calls`() {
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
    func `extract tool calls array markup`() {
        let text = #"""
        <tool_calls>[{"arguments":"{\"command\":\"ls -la\",\"workdir\":\"/tmp\"}","id":"call_1","name":"zsh","type":"function"}]</tool_calls>
        """#

        let calls = ToolCallParser.extract(from: text)

        #expect(calls.count == 1)
        #expect(calls[0].name == "zsh")
        #expect(calls[0].argumentsJSON.contains("ls -la"))
        #expect(calls[0].argumentsJSON.contains("/tmp"))
    }

    @Test
    func `strip tool calls array markup`() {
        let text = #"""
        Working on it.
        <tool_calls>[{"arguments":{"command":"ls -la"},"id":"call_1","name":"zsh"}]</tool_calls>
        Done queuing the tool.
        """#

        let stripped = ToolCallParser.stripToolCalls(from: text)

        #expect(!stripped.contains("<tool_calls>"))
        #expect(!stripped.contains("\"name\":\"zsh\""))
        #expect(stripped.contains("Working on it."))
        #expect(stripped.contains("Done queuing the tool."))
    }

    @Test
    func `malformed tool calls array markup is detected`() {
        let text = #"""
        <tool_calls>[{"arguments":{"content":"# PiChat Dependencies Summary","filePath":"/tmp/dependencies_summary.md"}, {"arguments":{"command":"ls -la dependencies_summary.md"}, {"name":"shell"}]</arg_value>
        """#

        #expect(ToolCallParser.containsToolMarkup(text))
        #expect(ToolCallParser.extract(from: text).isEmpty)
    }

    @Test
    func `contains tool markup detects malformed payloads`() {
        let text = #"""
        random preamble <tool_calls>[{"arguments":{"command":"ls"}}]</arg_value>
        """#

        #expect(ToolCallParser.containsToolMarkup(text))
    }

    @Test
    func `no tool calls`() {
        let text = "Plain response with no tool calls at all."
        #expect(ToolCallParser.extract(from: text).isEmpty)
        #expect(ToolCallParser.stripToolCalls(from: text) == text)
    }

    @Test
    func `build tool prompt`() {
        let tools: [ToolDefinition] = [
            .init(name: "read", description: "Read a file"),
            .init(name: "write", description: "Write a file")
        ]
        let prompt = ToolCallParser.buildToolPrompt(tools: tools)
        #expect(prompt.contains("read"))
        #expect(prompt.contains("write"))
        #expect(prompt.contains("<tool>"))
    }
}
