import Foundation
@testable import PiChat
import Testing

struct MCPToolFilterTests {
    @Test func `empty context still exposes built in tools`() async {
        let read = CustomTool(
            definition: ToolDefinition(name: "read", description: "Read a file"),
            handler: { _ in "" }
        )
        let mcp = CustomTool(
            definition: ToolDefinition(name: "vk__list", description: "List"),
            handler: { _ in "" }
        )
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: [read, mcp])
        )
        let names = await agent.filteredToolDefinitions(for: []).map(\.name)
        #expect(names.contains("read"))
        #expect(!names.contains("vk__list"))
    }

    @Test func `exposes vikunja tools when user mentions vikunja MCP`() async {
        let vikunjaTool = CustomTool(
            definition: ToolDefinition(name: "vk__create_task", description: "Create a Vikunja task"),
            handler: { _ in "{}" }
        )
        let webdavTool = CustomTool(
            definition: ToolDefinition(name: "files__read_file", description: "Read a WebDAV file"),
            handler: { _ in "{}" }
        )
        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "Use vikunja mcp to create the board."))])
        ]
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: [vikunjaTool, webdavTool])
        )

        let toolNames = await agent.filteredToolDefinitions(for: messages).map(\.name)

        #expect(toolNames.contains("vk__create_task"))
        #expect(!toolNames.contains("files__read_file"))
    }

    @Test func `exposes web DAV tools when user mentions web DAVMCP`() async {
        let vikunjaTool = CustomTool(
            definition: ToolDefinition(name: "vk__create_task", description: "Create a Vikunja task"),
            handler: { _ in "{}" }
        )
        let webdavTool = CustomTool(
            definition: ToolDefinition(name: "files__read_file", description: "Read a WebDAV file"),
            handler: { _ in "{}" }
        )
        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "Use webdav mcp to read notes.md."))])
        ]
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: [vikunjaTool, webdavTool])
        )

        let toolNames = await agent.filteredToolDefinitions(for: messages).map(\.name)

        #expect(!toolNames.contains("vk__create_task"))
        #expect(toolNames.contains("files__read_file"))
    }

    @Test func `exposes search tools when user mentions search MCP`() async {
        let searchTool = CustomTool(
            definition: ToolDefinition(name: "docs__search", description: "Search indexed documents"),
            handler: { _ in "[]" }
        )
        let writeTool = CustomTool(
            definition: ToolDefinition(name: "docs__write_file", description: "Write a WebDAV file"),
            handler: { _ in "{}" }
        )
        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "Use search mcp for the design note."))])
        ]
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: [searchTool, writeTool])
        )

        let toolNames = await agent.filteredToolDefinitions(for: messages).map(\.name)

        #expect(toolNames.contains("docs__search"))
        #expect(!toolNames.contains("docs__write_file"))
    }

    @Test func `exposes MCP tools when user asks what tools are available`() async {
        let vikunjaTool = CustomTool(
            definition: ToolDefinition(name: "vikunja__list_projects", description: "List Vikunja projects"),
            handler: { _ in "{}" }
        )
        let list = MCPListTool(tools: [vikunjaTool])
        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "What tools are available to you?"))])
        ]
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: [vikunjaTool, list])
        )

        let toolNames = await agent.filteredToolDefinitions(for: messages).map(\.name)

        #expect(toolNames.contains("mcp_list"))
        #expect(!toolNames.contains("vikunja__list_projects"))
    }

    @Test func `grow only keeps previously exposed MCP tools`() async {
        let vikunjaTool = CustomTool(
            definition: ToolDefinition(name: "vk__create_task", description: "Create a Vikunja task"),
            handler: { _ in "{}" }
        )
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: [vikunjaTool])
        )
        let first = [
            Message(role: .user, content: [.text(TextContent(text: "Use vikunja mcp to create the board."))])
        ]
        let second = [
            Message(role: .user, content: [.text(TextContent(text: "Thanks, what is 2+2?"))])
        ]

        let firstNames = await agent.filteredToolDefinitions(for: first).map(\.name)
        let secondNames = await agent.filteredToolDefinitions(for: second).map(\.name)

        #expect(firstNames.contains("vk__create_task"))
        #expect(secondNames.contains("vk__create_task"))
    }

    @Test func `reset clears exposed MCP tools`() async {
        let vikunjaTool = CustomTool(
            definition: ToolDefinition(name: "vk__create_task", description: "Create a Vikunja task"),
            handler: { _ in "{}" }
        )
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: [vikunjaTool])
        )
        _ = await agent.filteredToolDefinitions(for: [
            Message(role: .user, content: [.text(TextContent(text: "Use vikunja mcp to create the board."))])
        ])
        #expect(await agent.reset())
        let names = await agent.filteredToolDefinitions(for: [
            Message(role: .user, content: [.text(TextContent(text: "Thanks, what is 2+2?"))])
        ]).map(\.name)
        #expect(!names.contains("vk__create_task"))
    }

    @Test func `caps prefix expansion at max MCP schemas`() async {
        let vikunja = (1 ... 12).map { index in
            CustomTool(
                definition: ToolDefinition(
                    name: String(format: "vk__tool_%02d", index),
                    description: "Vikunja operation \(index)"
                ),
                handler: { _ in "{}" }
            )
        }
        let other = CustomTool(
            definition: ToolDefinition(name: "files__read_file", description: "Read a WebDAV file"),
            handler: { _ in "{}" }
        )
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: vikunja + [other]),
            config: AgentConfig(maxMCPSchemasPerRequest: 8)
        )
        let names = await agent.filteredToolDefinitions(for: [
            Message(role: .user, content: [.text(TextContent(text: "Use vk."))])
        ]).map(\.name)
        let vkNames = names.filter { $0.hasPrefix("vk__") }
        #expect(vkNames.count == 8)
        #expect(!names.contains("files__read_file"))
    }

    @Test func `exact tool name mention exceeds the cap`() async {
        let vikunja = (1 ... 12).map { index in
            CustomTool(
                definition: ToolDefinition(
                    name: String(format: "vk__tool_%02d", index),
                    description: "Vikunja operation \(index)"
                ),
                handler: { _ in "{}" }
            )
        }
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: vikunja),
            config: AgentConfig(maxMCPSchemasPerRequest: 1)
        )
        _ = await agent.filteredToolDefinitions(for: [
            Message(role: .user, content: [.text(TextContent(text: "Use vk."))])
        ])
        let names = await agent.filteredToolDefinitions(for: [
            Message(role: .user, content: [.text(TextContent(text: "Please call vk__tool_12."))])
        ]).map(\.name)
        #expect(names.contains("vk__tool_12"))
        #expect(names.filter { $0.hasPrefix("vk__") }.count >= 2)
    }

    @Test func `emits tools in canonical builtin order`() async {
        let tools: [any Tool] = [
            CustomTool(definition: ToolDefinition(name: "write", description: "w"), handler: { _ in "" }),
            CustomTool(definition: ToolDefinition(name: "read", description: "r"), handler: { _ in "" }),
            MCPListTool(tools: []),
            CustomTool(definition: ToolDefinition(name: "shell", description: "s"), handler: { _ in "" }),
            CustomTool(definition: ToolDefinition(name: "edit", description: "e"), handler: { _ in "" }),
            CustomTool(definition: ToolDefinition(name: "grep", description: "g"), handler: { _ in "" }),
            CustomTool(definition: ToolDefinition(name: "vk__list", description: "List"), handler: { _ in "" })
        ]
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: tools)
        )
        let names = await agent.filteredToolDefinitions(for: [
            Message(role: .user, content: [.text(TextContent(text: "Hello there."))])
        ]).map(\.name)
        #expect(names == ["read", "grep", "write", "edit", "shell", "context", "mcp_list"])
    }

    @Test func `filtered definitions are byte stable across calls`() async throws {
        let vikunjaTool = CustomTool(
            definition: ToolDefinition(name: "vk__create_task", description: "Create a Vikunja task"),
            handler: { _ in "{}" }
        )
        let read = CustomTool(
            definition: ToolDefinition(name: "read", description: "Read a file"),
            handler: { _ in "" }
        )
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: [vikunjaTool, read])
        )
        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "Use vikunja mcp to create the board."))])
        ]
        let first = await agent.filteredToolDefinitions(for: messages)
        let second = await agent.filteredToolDefinitions(for: messages)
        #expect(first == second)
        let firstBody = OpenAIRequestBody(
            model: "test",
            messages: messages,
            tools: first,
            options: StreamOptions(),
            visionDisabledModels: []
        )
        let secondBody = OpenAIRequestBody(
            model: "test",
            messages: messages,
            tools: second,
            options: StreamOptions(),
            visionDisabledModels: []
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let firstData = try encoder.encode(firstBody)
        let secondData = try encoder.encode(secondBody)
        #expect(firstData == secondData)
    }

    @Test func `keeps MCP exposed after assistant uses tool in prior turn`() async {
        let vikunjaTool = CustomTool(
            definition: ToolDefinition(name: "vikunja__create_project", description: "Create a Vikunja project"),
            handler: { _ in "{}" }
        )
        let webdavTool = CustomTool(
            definition: ToolDefinition(name: "files__read_file", description: "Read a WebDAV file"),
            handler: { _ in "{}" }
        )
        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "Create the project."))]),
            Message(
                role: .assistant,
                content: [.toolCall(ToolCallBlock(id: "call_1", name: "vikunja__create_project", arguments: [:]))]
            ),
            Message(
                role: .tool,
                content: [.text(TextContent(text: "Created"))],
                toolCallID: "call_1",
                toolName: "vikunja__create_project"
            ),
            Message(role: .user, content: [.text(TextContent(text: "Now add a task to it."))])
        ]
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: [vikunjaTool, webdavTool])
        )

        let toolNames = await agent.filteredToolDefinitions(for: messages).map(\.name)

        #expect(toolNames.contains("vikunja__create_project"))
        #expect(!toolNames.contains("files__read_file"))
    }

    @Test func `exposes MCP after assistant thinking mentions tool`() async {
        let searchTool = CustomTool(
            definition: ToolDefinition(name: "docs__search", description: "Search indexed documents"),
            handler: { _ in "[]" }
        )
        let writeTool = CustomTool(
            definition: ToolDefinition(name: "docs__write_file", description: "Write a document"),
            handler: { _ in "{}" }
        )
        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "Find the design doc."))]),
            Message(
                role: .assistant,
                content: [.text(TextContent(text: "I should use docs__search to find the design document."))]
            ),
            Message(role: .user, content: [.text(TextContent(text: "Go ahead."))])
        ]
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: [searchTool, writeTool])
        )

        let toolNames = await agent.filteredToolDefinitions(for: messages).map(\.name)

        #expect(toolNames.contains("docs__search"))
        #expect(!toolNames.contains("docs__write_file"))
    }

    @Test func `generic MCP word does not expose all tools`() async {
        let vikunjaTool = CustomTool(
            definition: ToolDefinition(name: "vikunja__list_projects", description: "List Vikunja projects"),
            handler: { _ in "{}" }
        )
        let webdavTool = CustomTool(
            definition: ToolDefinition(name: "files__read_file", description: "Read a WebDAV file"),
            handler: { _ in "{}" }
        )
        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "Use mcp for this."))])
        ]
        let agent = Agent(
            provider: MCPFilterNoOpProvider(),
            tools: ToolRegistry(tools: [vikunjaTool, webdavTool])
        )

        let toolNames = await agent.filteredToolDefinitions(for: messages).map(\.name)

        #expect(!toolNames.contains("vikunja__list_projects"))
        #expect(!toolNames.contains("files__read_file"))
    }
}

private final class MCPFilterNoOpProvider: Provider {
    let name = "noop"
    let modelID = "noop"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.textDelta("Done."))
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}
