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
        #expect(prompt.contains("Project folder: /Users/user/MyProject"))
        #expect(prompt.contains("You are a helpful assistant"))
        #expect(prompt.contains("All read, write, edit, and shell tools use this as the working directory"))
        #expect(!prompt.contains("Current working directory"))
        #expect(!prompt.contains("Project files:"))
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
    func systemPromptDoesNotEnumerateProjectFiles() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("PiChatTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        try "test content".write(to: tmp.appendingPathComponent("test.swift"), atomically: true, encoding: .utf8)
        try "another".write(to: tmp.appendingPathComponent("readme.md"), atomically: true, encoding: .utf8)

        let prompt = ProjectContext.buildSystemPrompt(
            base: "You are a helpful assistant.",
            projectPath: tmp.path
        )
        #expect(prompt.contains("Project folder: \(tmp.path)"))
        #expect(!prompt.contains("test.swift"))
        #expect(!prompt.contains("readme.md"))
        #expect(!prompt.contains("Project files:"))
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
