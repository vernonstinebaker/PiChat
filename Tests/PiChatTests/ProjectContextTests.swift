import Foundation
@testable import PIChat
import Testing

struct ProjectContextTests {
    @Test
    func systemPromptWithProjectFolder() {
        let prompt = ProjectContext.buildSystemPrompt(
            base: "You are a helpful assistant.",
            projectPath: "/Users/user/MyProject"
        )
        #expect(prompt.contains("Selected project folder: MyProject"))
        #expect(prompt.contains("You are a helpful assistant"))
        #expect(prompt.contains("Use this folder as the default location"))
        #expect(!prompt.contains("Current working directory"))
    }

    @Test
    func systemPromptWithoutProject() {
        let prompt = ProjectContext.buildSystemPrompt(
            base: "You are a helpful assistant.",
            projectPath: nil
        )
        #expect(prompt == "You are a helpful assistant.")
        #expect(!prompt.contains("Selected project folder"))
    }

    @Test
    func listFilesInProject() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("PiChatTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        try "test content".write(to: tmp.appendingPathComponent("test.swift"), atomically: true, encoding: .utf8)
        try "another".write(to: tmp.appendingPathComponent("readme.md"), atomically: true, encoding: .utf8)

        let context = ProjectContext.listFiles(at: tmp.path, maxFiles: 10)
        #expect(context.contains("test.swift"))
        #expect(context.contains("readme.md"))
    }
}

struct CustomToolTests {
    @Test
    func customToolRegistration() {
        var tools = ToolRegistry.defaultTools()
        let initialCount = tools.definitions().count

        let def = ToolDefinition(
            name: "greet",
            description: "Says hello",
            inputSchema: ["type": .string("object")]
        )
        let customTool = CustomTool(definition: def) { call in
            "Hello, \(call.argumentsJSON)"
        }
        tools.register(customTool)

        #expect(tools.definitions().count == initialCount + 1)
        #expect(tools.definitions().contains { $0.name == "greet" })
    }

    @Test
    func customToolExecution() async throws {
        var tools = ToolRegistry.defaultTools()
        let customTool = CustomTool(
            definition: ToolDefinition(name: "echo", description: "Echoes input")
        ) { call in
            "Echo: \(call.argumentsJSON)"
        }
        tools.register(customTool)

        let result = try await tools.execute(
            toolCall: ToolCall(id: "1", name: "echo", argumentsJSON: #"{"text":"hi"}"#)
        )
        #expect(result == #"Echo: {"text":"hi"}"#)
    }
}
