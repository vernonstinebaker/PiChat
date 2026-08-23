import Foundation
@testable import PiChat
import Testing

struct MCPListToolTests {
    @Test func `description tells the model when to call it`() {
        let tool = MCPListTool(tools: [])
        #expect(tool.definition.name == "mcp_list")
        #expect(tool.definition.description.contains("Call this when asked which tools or servers are available"))
    }

    @Test func `execute lists name and description not schemas`() async throws {
        let vikunja = CustomTool(
            definition: ToolDefinition(name: "vikunja__list_projects", description: "List Vikunja projects"),
            handler: { _ in "{}" }
        )
        let tool = MCPListTool(tools: [vikunja])
        let output = try await tool.execute(ToolCall(id: "c1", name: "mcp_list", argumentsJSON: "{}"))
        #expect(output.contains("vikunja__list_projects"))
        #expect(output.contains("List Vikunja projects"))
        #expect(!output.contains("\"type\""))
        #expect(!output.contains("inputSchema"))
    }
}
