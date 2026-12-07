import Foundation
@testable import PiChat
import Testing

struct ContextEditingTests {
    // MARK: - Definition

    @Test func `definition advertises status and prune`() {
        let definition = contextToolDefinition
        #expect(definition.name == "context")
        #expect(definition.description.contains("status"))
        #expect(definition.description.contains("prune"))
        #expect(definition.inputSchema["required"] == .array([.string("action")]))

        guard
            case let .object(properties)? = definition.inputSchema["properties"],
            case let .object(action)? = properties["action"] else
        {
            Issue.record("context definition is missing the action property schema")
            return
        }
        #expect(action["type"] == .string("string"))
        #expect(action["enum"] == .array([.string("status"), .string("prune")]))
        #expect(properties["keepRecent"] != nil)
    }

    // MARK: - Parsing

    @Test func `parse status`() {
        #expect(ContextCommand.parse(#"{"action":"status"}"#) == .status)
    }

    @Test func `parse prune defaults to twenty recent messages`() {
        #expect(ContextCommand.parse(#"{"action":"prune"}"#) == .prune(keepRecent: 20))
    }

    @Test func `parse prune clamps to the supported range`() {
        #expect(ContextCommand.parse(#"{"action":"prune","keepRecent":1}"#) == .prune(keepRecent: 8))
        #expect(ContextCommand.parse(#"{"action":"prune","keepRecent":9999}"#) == .prune(keepRecent: 200))
        #expect(ContextCommand.parse(#"{"action":"prune","keepRecent":42}"#) == .prune(keepRecent: 42))
    }

    @Test func `parse rejects unknown actions and malformed arguments`() {
        guard case .invalid = ContextCommand.parse(#"{"action":"explode"}"#) else {
            Issue.record("unknown action must be invalid")
            return
        }
        guard case .invalid = ContextCommand.parse("not json") else {
            Issue.record("malformed JSON must be invalid")
            return
        }
        guard case .invalid = ContextCommand.parse(#"{"action":"prune","keepRecent":"many"}"#) else {
            Issue.record("non-integer keepRecent must be invalid")
            return
        }
        guard case .invalid = ContextCommand.parse(#"{"keepRecent":8}"#) else {
            Issue.record("missing action must be invalid")
            return
        }
    }

    // MARK: - Prune

    @Test func `prune preserves the system prefix`() {
        var messages = [Message(role: .system, content: [.text(TextContent(text: "System"))])]
        messages += (0 ..< 20).map { index in
            message(index.isMultiple(of: 2) ? .user : .assistant, "m\(index)")
        }

        let result = ContextEditor.prune(messages, keepRecent: 8)

        #expect(result.changed)
        #expect(result.messages.first?.role == .system)
        #expect(result.messages.first?.contentText == "System")
    }

    @Test func `prune keeps the recent window and inserts one summary`() {
        var messages = [Message(role: .system, content: [.text(TextContent(text: "System"))])]
        messages += (0 ..< 20).map { index in
            message(index.isMultiple(of: 2) ? .user : .assistant, "m\(index)")
        }

        let result = ContextEditor.prune(messages, keepRecent: 8)

        #expect(result.messages.filter { $0.contentText.hasPrefix(ContextEditor.summaryPrefix) }.count == 1)
        #expect(result.messages.suffix(8).map(\.id) == messages.suffix(8).map(\.id))
        #expect(result.messages.count == 1 + 1 + 8)
        #expect(result.removedCount == 12)
    }

    @Test func `prune never splits a tool call from its results`() {
        let messages: [Message] = [
            message(.system, "System"),
            message(.user, "old request"),
            toolCallMessage(id: "c0"),
            message(.tool, "r0a", toolCallID: "c0"),
            message(.tool, "r0b", toolCallID: "c0"),
            message(.assistant, "filler 1"),
            message(.assistant, "filler 2"),
            message(.assistant, "filler 3"),
            message(.user, "current request"),
            message(.assistant, "filler 4"),
            message(.assistant, "filler 5")
        ]

        let result = ContextEditor.prune(messages, keepRecent: 8)

        #expect(result.changed)
        #expect(result.messages.contains { $0.id == messages[2].id })
        #expect(result.messages.count(where: { $0.toolCallID == "c0" }) == 2)
        #expect(result.messages.first?.role == .system)
    }

    @Test func `prune never removes the last user message or what follows`() {
        var messages = [Message(role: .system, content: [.text(TextContent(text: "System"))])]
        messages += (0 ..< 6).map { index in
            message(index.isMultiple(of: 2) ? .user : .assistant, "early\(index)")
        }
        let protectedStart = messages.count
        messages.append(message(.user, "current request"))
        messages += (0 ..< 14).map { index in
            message(index.isMultiple(of: 2) ? .assistant : .tool, "late\(index)")
        }

        let result = ContextEditor.prune(messages, keepRecent: 8)

        #expect(result.changed)
        #expect(result.messages.suffix(messages.count - protectedStart).map(\.id)
            == messages.suffix(messages.count - protectedStart).map(\.id))
    }

    @Test func `prune leaves a short conversation unchanged`() {
        let messages: [Message] = [
            message(.system, "System"),
            message(.user, "hello"),
            message(.assistant, "hi"),
            message(.user, "again"),
            message(.assistant, "hello again")
        ]

        let result = ContextEditor.prune(messages, keepRecent: 8)

        #expect(!result.changed)
        #expect(result.messages == messages)
        #expect(result.removedCount == 0)
    }

    // MARK: - Agent integration

    @Test func `agent prunes its context and emits the replaced messages`() async throws {
        let provider = ContextScriptedProvider(argumentsJSON: #"{"action":"prune","keepRecent":8}"#)
        let seed = pruningSeed()
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [readTool]),
            initialMessages: seed
        )
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Please prune") {
            events.append(event)
        }

        let replaced = events.compactMap { event -> [Message]? in
            if case let .messagesReplaced(messages) = event {
                return messages
            }
            return nil
        }
        let payload = try #require(replaced.last)
        let finalMessages = await agent.messages

        #expect(finalMessages.first?.role == .system)
        #expect(finalMessages.count(where: { $0.contentText.hasPrefix(ContextEditor.summaryPrefix) }) == 1)
        #expect(finalMessages.contains { $0.role == .tool && $0.toolCallID == "ctx_1" })
        #expect(payload.last?.toolCallID == "ctx_1", "replaced payload must include the just-appended result")
        #expect(Array(finalMessages.prefix(payload.count)) == payload)
    }

    @Test func `status reports the meter without removing messages`() async throws {
        let provider = ContextScriptedProvider(argumentsJSON: #"{"action":"status"}"#)
        let seed = pruningSeed()
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [readTool]),
            initialMessages: seed
        )
        let countBefore = await agent.messages.count
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "How is my context?") {
            events.append(event)
        }

        let finalMessages = await agent.messages
        let toolResult = finalMessages.first { $0.role == .tool && $0.toolCallID == "ctx_1" }

        #expect(!events.contains { event in
            if case .messagesReplaced = event {
                return true
            }
            return false
        })
        #expect(finalMessages.count == countBefore + 4)
        #expect(seed.allSatisfy { seeded in finalMessages.contains { $0.id == seeded.id } })
        #expect(toolResult?.contentText.contains("[meter]") == true)
        #expect(toolResult?.contentText.contains("messages") == true)
        #expect(toolResult?.contentText.contains("threshold") == true)
    }

    @Test func `status honors the configured meter detail`() async throws {
        let provider = ContextScriptedProvider(argumentsJSON: #"{"action":"status"}"#)
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [readTool]),
            config: AgentConfig(meterDetail: .short),
            initialMessages: pruningSeed()
        )
        for try await _ in agent.run(input: "How is my context?") {}

        let finalMessages = await agent.messages
        let toolResult = finalMessages.first { $0.role == .tool && $0.toolCallID == "ctx_1" }

        #expect(toolResult?.contentText.contains("[meter] ~") == true)
        #expect(toolResult?.contentText.contains("[meter] context") == false)
    }

    @Test func `invalid action explains the error without replacing messages`() async throws {
        let provider = ContextScriptedProvider(argumentsJSON: #"{"action":"explode"}"#)
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [readTool]),
            initialMessages: pruningSeed()
        )
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Break it") {
            events.append(event)
        }

        let finalMessages = await agent.messages
        let toolResult = finalMessages.first { $0.role == .tool && $0.toolCallID == "ctx_1" }

        #expect(toolResult?.contentText.contains("unknown action") == true)
        #expect(!events.contains { event in
            if case .messagesReplaced = event {
                return true
            }
            return false
        })
        #expect(events.contains { event in
            if case let .runEnd(outcome) = event {
                return outcome.kind == .completed
            }
            return false
        })
    }

    @Test func `disabled context tool is not advertised`() async throws {
        let enabled = CapturingProvider(modelID: "mock")
        let enabledAgent = Agent(provider: enabled, tools: ToolRegistry(tools: [readTool]))
        for try await _ in enabledAgent.run(input: "Hi") {}
        #expect(await enabled.capturedTools.map(\.name).contains("context"))

        let disabled = CapturingProvider(modelID: "mock")
        let disabledAgent = Agent(
            provider: disabled,
            tools: ToolRegistry(tools: [readTool]),
            config: AgentConfig(contextToolEnabled: false)
        )
        for try await _ in disabledAgent.run(input: "Hi") {}
        let disabledNames = await disabled.capturedTools.map(\.name)
        #expect(!disabledNames.contains("context"))
    }

    // MARK: - Fixtures

    private var readTool: CustomTool {
        CustomTool(definition: ToolDefinition(name: "read", description: "reads"), handler: { _ in "" })
    }

    private func pruningSeed() -> [Message] {
        var seed = [Message(role: .system, content: [.text(TextContent(text: "System"))])]
        seed += (0 ..< 12).map { index in
            message(index.isMultiple(of: 2) ? .user : .assistant, "seed \(index)")
        }
        return seed
    }

    private func message(
        _ role: MessageRole,
        _ text: String,
        toolCallID: String? = nil
    ) -> Message {
        Message(
            role: role,
            content: [.text(TextContent(text: text))],
            toolCallID: toolCallID,
            toolName: toolCallID == nil ? nil : "read"
        )
    }

    private func toolCallMessage(id: String) -> Message {
        Message(
            role: .assistant,
            content: [.toolCall(ToolCallBlock(id: id, name: "read", arguments: [:]))]
        )
    }
}

final class ContextScriptedProvider: Provider, @unchecked Sendable {
    let name = "context-scripted"
    let modelID = "context-scripted"
    private let turns = Locked(0)
    private let argumentsJSON: String

    init(argumentsJSON: String) {
        self.argumentsJSON = argumentsJSON
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let turn = await turns.next()
                continuation.yield(.start)
                if turn == 1 {
                    continuation.yield(.toolCallStart(id: "ctx_1", name: "context"))
                    continuation.yield(.toolCallDelta(delta: argumentsJSON))
                    continuation.yield(.toolCallEnd)
                    continuation.yield(.done(finishReason: .toolCalls))
                } else {
                    continuation.yield(.textDelta("Final answer."))
                    continuation.yield(.done(finishReason: .stop))
                }
                continuation.finish()
            }
        }
    }
}
