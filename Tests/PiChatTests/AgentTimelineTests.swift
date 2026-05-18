import Foundation
@testable import PIChat
import Testing

struct AgentTimelineTests {
    @Test
    func builderGroupsMessagesIntoSeparateRunsPerPrompt() {
        let firstPrompt = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            role: .user,
            content: [.text(TextContent(text: "First prompt"))]
        )
        let firstAssistant = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            role: .assistant,
            content: [
                .thinking(ThinkingContent(thinking: "Plan A")),
                .toolCall(ToolCallBlock(id: "tool-1", name: "read", arguments: ["path": .string("Package.swift")])),
                .text(TextContent(text: "First answer"))
            ]
        )
        let firstTool = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
            role: .tool,
            content: [.text(TextContent(text: "tool output"))],
            toolName: "read"
        )
        let secondPrompt = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!,
            role: .user,
            content: [.text(TextContent(text: "Second prompt"))]
        )
        let secondAssistant = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!,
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
    func builderAddsStreamingAndErrorEntriesToCurrentRun() {
        let prompt = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000011")!,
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
    func builderAddsPendingAssistantWhenStreamingWithoutEntries() {
        let prompt = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000021")!,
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
    func builderSplitsThinkTagsIntoReasoningAndResponseEntries() {
        let prompt = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000031")!,
            role: .user,
            content: [.text(TextContent(text: "Hello"))]
        )
        let assistant = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000032")!,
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
    func builderPreservesMultipleThinkingStepsAcrossToolTurns() {
        let prompt = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000041")!,
            role: .user,
            content: [.text(TextContent(text: "Do the thing"))]
        )
        let firstAssistant = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000042")!,
            role: .assistant,
            content: [
                .thinking(ThinkingContent(thinking: "First thinking")),
                .toolCall(ToolCallBlock(id: "tool-1", name: "read", arguments: [:]))
            ]
        )
        let toolResult = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000043")!,
            role: .tool,
            content: [.text(TextContent(text: "read output"))],
            toolName: "read"
        )
        let secondAssistant = Message(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000044")!,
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
}
