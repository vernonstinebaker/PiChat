@testable import PiChat
import Testing

struct MCPToolKeywordIndexTests {
    @Test func `exposes tool when action term matches`() {
        let tool = ToolDefinition(
            name: "docs__search",
            description: "Search indexed documents",
            inputSchema: [:]
        )
        let index = MCPToolKeywordIndex(tools: [tool])
        let context = ToolMatchContext(messages: [
            Message(role: .user, content: [.text(TextContent(text: "Search for the report."))])
        ])

        let matches = index.matchingToolNames(for: context)

        #expect(matches.contains("docs__search"))
    }

    @Test func `exposes tool when two description tokens match`() {
        let tool = ToolDefinition(
            name: "docs__search",
            description: "Search indexed documents",
            inputSchema: [:]
        )
        let index = MCPToolKeywordIndex(tools: [tool])
        let context = ToolMatchContext(messages: [
            Message(role: .user, content: [.text(TextContent(text: "Find indexed docs."))])
        ])

        let matches = index.matchingToolNames(for: context)

        #expect(matches.contains("docs__search"))
    }

    @Test func `exposes all tools when server prefix is mentioned`() {
        let search = ToolDefinition(name: "docs__search", description: "Search", inputSchema: [:])
        let write = ToolDefinition(name: "docs__write_file", description: "Write", inputSchema: [:])
        let index = MCPToolKeywordIndex(tools: [search, write])
        let context = ToolMatchContext(messages: [
            Message(role: .user, content: [.text(TextContent(text: "Use docs."))])
        ])

        let matches = index.matchingToolNames(for: context)

        #expect(matches.contains("docs__search"))
        #expect(matches.contains("docs__write_file"))
    }

    @Test func `narrows to exact tool name when named explicitly`() {
        let search = ToolDefinition(name: "docs__search", description: "Search", inputSchema: [:])
        let write = ToolDefinition(name: "docs__write_file", description: "Write", inputSchema: [:])
        let index = MCPToolKeywordIndex(tools: [search, write])
        let context = ToolMatchContext(messages: [
            Message(
                role: .assistant,
                content: [.text(TextContent(text: "I will use docs__search."))]
            ),
            Message(role: .user, content: [.text(TextContent(text: "Go ahead."))])
        ])

        let matches = index.matchingToolNames(for: context)

        #expect(matches.contains("docs__search"))
        #expect(!matches.contains("docs__write_file"))
    }

    @Test func `exposes tool when parameter name matches`() {
        let tool = ToolDefinition(
            name: "email__send",
            description: "Send a message",
            inputSchema: [
                "type": "object",
                "properties": [
                    "recipient": [
                        "type": "string",
                        "description": "The email address"
                    ]
                ]
            ]
        )
        let index = MCPToolKeywordIndex(tools: [tool])
        let context = ToolMatchContext(messages: [
            Message(role: .user, content: [.text(TextContent(text: "Set the recipient."))])
        ])

        let matches = index.matchingToolNames(for: context)

        #expect(matches.contains("email__send"))
    }

    @Test func `exposes tool when parameter description matches`() {
        let tool = ToolDefinition(
            name: "files__compress",
            description: "Archive files",
            inputSchema: [
                "type": "object",
                "properties": [
                    "output": [
                        "type": "string",
                        "description": "The zip archive path"
                    ]
                ]
            ]
        )
        let index = MCPToolKeywordIndex(tools: [tool])
        let context = ToolMatchContext(messages: [
            Message(role: .user, content: [.text(TextContent(text: "Create a zip archive."))])
        ])

        let matches = index.matchingToolNames(for: context)

        #expect(matches.contains("files__compress"))
    }

    @Test func `does not expose tool for generic word`() {
        let tool = ToolDefinition(
            name: "docs__search",
            description: "Search indexed documents",
            inputSchema: [:]
        )
        let index = MCPToolKeywordIndex(tools: [tool])
        let context = ToolMatchContext(messages: [
            Message(role: .user, content: [.text(TextContent(text: "Do something."))])
        ])

        let matches = index.matchingToolNames(for: context)

        #expect(!matches.contains("docs__search"))
    }

    @Test func `context extracts recent tool names from tool calls and results`() {
        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "Call it."))]),
            Message(
                role: .assistant,
                content: [.toolCall(ToolCallBlock(id: "call_1", name: "docs__search", arguments: [:]))]
            ),
            Message(
                role: .tool,
                content: [.text(TextContent(text: "Done"))],
                toolCallID: "call_1",
                toolName: "docs__search"
            )
        ]
        let context = ToolMatchContext(messages: messages)

        #expect(context.recentToolNames.contains("docs__search"))
        #expect(context.rawText.contains("docs__search"))
    }
}
