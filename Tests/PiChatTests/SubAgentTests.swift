import Foundation
import Testing
@testable import PIChat

struct SubAgentTests {
    @Test
    func testParseSubAgentFromMarkdown() {
        let markdown = """
        # AGENTS.md

        ## Sub-Agents

        ### code-reviewer
        Reviews code for style, performance, and bugs.
        Tools: read, zsh

        ### test-writer
        Writes unit tests for existing code.
        Tools: read, write, zsh
        """
        let agents = SubAgentLoader.parse(markdown)
        #expect(agents.count == 2)
        #expect(agents[0].name == "code-reviewer")
        #expect(agents[0].description.contains("Reviews code"))
        #expect(agents[0].tools == ["read", "zsh"])
        #expect(agents[1].name == "test-writer")
        #expect(agents[1].tools == ["read", "write", "zsh"])
    }

    @Test
    func testBuildDelegationPrompt() {
        let agents = [
            SubAgentDefinition(
                name: "code-reviewer",
                description: "Reviews code",
                systemPrompt: "You review code for bugs.",
                tools: ["read"]
            )
        ]
        let prompt = SubAgentLoader.buildDelegationPrompt(agents: agents)
        #expect(prompt.contains("code-reviewer"))
        #expect(prompt.contains("Reviews code"))
        #expect(prompt.contains("You review code for bugs"))
        #expect(prompt.contains("Available tools: read"))
    }

    @Test
    func testEmptyAgentsReturnsEmptyPrompt() {
        let prompt = SubAgentLoader.buildDelegationPrompt(agents: [])
        #expect(prompt.isEmpty)
    }

    @Test
    func testParseNoSubAgents() {
        let markdown = "# AGENTS.md\n\nJust some notes, no sub-agents defined."
        let agents = SubAgentLoader.parse(markdown)
        #expect(agents.isEmpty)
    }
}
