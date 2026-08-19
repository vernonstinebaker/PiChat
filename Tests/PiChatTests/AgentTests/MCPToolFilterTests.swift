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
        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "What tools are available to you?"))])
        ]
        let agent = Agent(provider: MCPFilterNoOpProvider(), tools: ToolRegistry(tools: [vikunjaTool]))

        let toolNames = await agent.filteredToolDefinitions(for: messages).map(\.name)

        #expect(toolNames.contains("vikunja__list_projects"))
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
