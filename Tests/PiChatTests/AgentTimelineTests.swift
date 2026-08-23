import Foundation
@testable import PiChat
import Testing

struct AgentTimelineTests {
    @Test
    func `builder groups messages into separate runs per prompt`() throws {
        let firstPrompt = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001")),
            role: .user,
            content: [.text(TextContent(text: "First prompt"))]
        )
        let firstAssistant = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002")),
            role: .assistant,
            content: [
                .thinking(ThinkingContent(thinking: "Plan A")),
                .toolCall(ToolCallBlock(id: "tool-1", name: "read", arguments: ["path": .string("Package.swift")])),
                .text(TextContent(text: "First answer"))
            ]
        )
        let firstTool = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000003")),
            role: .tool,
            content: [.text(TextContent(text: "tool output"))],
            toolName: "read"
        )
        let secondPrompt = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000004")),
            role: .user,
            content: [.text(TextContent(text: "Second prompt"))]
        )
        let secondAssistant = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000005")),
            role: .assistant,
            content: [.text(TextContent(text: "Second answer"))]
        )

        let runs = AgentTimelineBuilder.build(
            from: [firstPrompt, firstAssistant, firstTool, secondPrompt, secondAssistant],
            isStreaming: false,
            currentToolName: nil,
            lastError: nil
        )

        #expect(runs.count == 2)
        #expect(runs[0].prompt?.contentText == "First prompt")
        #expect(runs[0].entries.count == 4)
        #expect(runs[1].prompt?.contentText == "Second prompt")
        #expect(runs[1].entries.count == 1)

        if case let .assistant(_, content, reasoning) = runs[0].entries[0] {
            #expect(content.isEmpty)
            #expect(reasoning == "Plan A")
        } else {
            Issue.record("Expected first timeline entry to be assistant reasoning")
        }

        if case let .toolCall(_, name, arguments) = runs[0].entries[1] {
            #expect(name == "read")
            #expect(arguments.contains("Package.swift"))
        } else {
            Issue.record("Expected second timeline entry to be a tool call")
        }

        if case let .assistant(_, content, reasoning) = runs[0].entries[2] {
            #expect(content == "First answer")
            #expect(reasoning == nil)
        } else {
            Issue.record("Expected third timeline entry to be assistant output")
        }

        if case let .toolResult(_, name, content) = runs[0].entries[3] {
            #expect(name == "read")
            #expect(content == "tool output")
        } else {
            Issue.record("Expected fourth timeline entry to be a tool result")
        }
    }

    @Test
    func `builder adds streaming and error entries to current run`() throws {
        let prompt = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000011")),
            role: .user,
            content: [.text(TextContent(text: "Pending prompt"))]
        )

        let runs = AgentTimelineBuilder.build(
            from: [prompt],
            isStreaming: true,
            currentToolName: "shell",
            lastError: "The request timed out."
        )

        #expect(runs.count == 1)
        #expect(runs[0].prompt?.contentText == "Pending prompt")
        #expect(runs[0].entries.count == 2)

        if case let .runningTool(_, name) = runs[0].entries[0] {
            #expect(name == "shell")
        } else {
            Issue.record("Expected running tool entry")
        }

        if case let .error(_, content) = runs[0].entries[1] {
            #expect(content == "The request timed out.")
        } else {
            Issue.record("Expected error entry")
        }
    }

    @Test
    func `builder adds pending assistant when streaming without entries`() throws {
        let prompt = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000021")),
            role: .user,
            content: [.text(TextContent(text: "Hello"))]
        )

        let runs = AgentTimelineBuilder.build(
            from: [prompt],
            isStreaming: true,
            currentToolName: nil,
            lastError: nil
        )

        #expect(runs.count == 1)
        #expect(runs[0].entries.count == 1)

        if case .pendingAssistant = runs[0].entries[0] {
        } else {
            Issue.record("Expected pending assistant entry")
        }
    }

    @Test
    func `builder splits think tags into reasoning and response entries`() throws {
        let prompt = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000031")),
            role: .user,
            content: [.text(TextContent(text: "Hello"))]
        )
        let assistant = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000032")),
            role: .assistant,
            content: [.text(TextContent(text: "<think>Plan first</think>Final answer"))]
        )

        let runs = AgentTimelineBuilder.build(
            from: [prompt, assistant],
            isStreaming: false,
            currentToolName: nil,
            lastError: nil
        )

        #expect(runs.count == 1)
        #expect(runs[0].entries.count == 2)

        if case let .assistant(_, content, reasoning) = runs[0].entries[0] {
            #expect(content.isEmpty)
            #expect(reasoning == "Plan first")
        } else {
            Issue.record("Expected first timeline entry to be extracted reasoning")
        }

        if case let .assistant(_, content, reasoning) = runs[0].entries[1] {
            #expect(content == "Final answer")
            #expect(reasoning == nil)
        } else {
            Issue.record("Expected second timeline entry to be extracted response")
        }
    }

    @Test
    func `builder preserves multiple thinking steps across tool turns`() throws {
        let prompt = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000041")),
            role: .user,
            content: [.text(TextContent(text: "Do the thing"))]
        )
        let firstAssistant = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000042")),
            role: .assistant,
            content: [
                .thinking(ThinkingContent(thinking: "First thinking")),
                .toolCall(ToolCallBlock(id: "tool-1", name: "read", arguments: [:]))
            ]
        )
        let toolResult = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000043")),
            role: .tool,
            content: [.text(TextContent(text: "read output"))],
            toolName: "read"
        )
        let secondAssistant = try Message(
            id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000044")),
            role: .assistant,
            content: [
                .thinking(ThinkingContent(thinking: "Second thinking")),
                .text(TextContent(text: "Final answer"))
            ]
        )

        let runs = AgentTimelineBuilder.build(
            from: [prompt, firstAssistant, toolResult, secondAssistant],
            isStreaming: false,
            currentToolName: nil,
            lastError: nil
        )

        #expect(runs.count == 1)
        #expect(runs[0].entries.count == 5)

        if case let .assistant(_, _, reasoning) = runs[0].entries[0] {
            #expect(reasoning == "First thinking")
        } else {
            Issue.record("Expected first thinking entry")
        }

        if case let .toolCall(_, name, _) = runs[0].entries[1] {
            #expect(name == "read")
        } else {
            Issue.record("Expected tool call entry")
        }

        if case let .toolResult(_, name, content) = runs[0].entries[2] {
            #expect(name == "read")
            #expect(content == "read output")
        } else {
            Issue.record("Expected tool result entry")
        }

        if case let .assistant(_, _, reasoning) = runs[0].entries[3] {
            #expect(reasoning == "Second thinking")
        } else {
            Issue.record("Expected second thinking entry")
        }

        if case let .assistant(_, content, reasoning) = runs[0].entries[4] {
            #expect(content == "Final answer")
            #expect(reasoning == nil)
        } else {
            Issue.record("Expected final response entry")
        }
    }

    @Test func `builder appends loop observations to the current run`() {
        let prompt = Message(role: .user, content: [.text(TextContent(text: "Read it"))])
        let observation = ToolLoopObservation(level: .warn, tool: "read", count: 2, warningKey: "read|{}")
        let runs = AgentTimelineBuilder.build(
            from: [prompt],
            isStreaming: false,
            currentToolName: nil,
            lastError: nil,
            loopObservations: [observation]
        )
        #expect(runs.count == 1)
        guard case let .loop(_, level, tool, count) = runs[0].entries.last else {
            Issue.record("Expected a loop caption entry")
            return
        }
        #expect(level == "warn")
        #expect(tool == "read")
        #expect(count == 2)
    }
}
