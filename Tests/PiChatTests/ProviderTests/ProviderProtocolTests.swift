import Foundation
@testable import PIChat
import Testing

struct ProviderProtocolTests {
    @Test func streamOptionsDefaultValues() {
        let options = StreamOptions()
        #expect(options.temperature == nil)
        #expect(options.maxTokens == nil)
        #expect(options.includeReasoning == false)
        #expect(options.toolChoice == nil)
        #expect(options.headers.isEmpty)
    }

    @Test func streamOptionsCustomValues() {
        let options = StreamOptions(
            temperature: 0.7,
            maxTokens: 4096,
            includeReasoning: true,
            toolChoice: .auto,
            headers: ["X-Custom": "value"]
        )
        #expect(options.temperature == 0.7)
        #expect(options.maxTokens == 4096)
        #expect(options.includeReasoning == true)
        #expect(options.toolChoice == .auto)
        #expect(options.headers["X-Custom"] == "value")
    }

    @Test func toolChoiceRawValues() {
        #expect(ToolChoice.auto.rawValue == "auto")
        #expect(ToolChoice.required.rawValue == "required")
        #expect(ToolChoice.none.rawValue == "none")
    }

    @Test func messageRoleRawValues() {
        #expect(MessageRole.system.rawValue == "system")
        #expect(MessageRole.user.rawValue == "user")
        #expect(MessageRole.assistant.rawValue == "assistant")
        #expect(MessageRole.tool.rawValue == "tool")
    }

    @Test func messageCreationAndProperties() {
        let content: [MessageContent] = [.text(TextContent(text: "Hello"))]
        let message = Message(
            role: .user,
            content: content
        )
        #expect(message.role == .user)
        #expect(message.content.count == 1)
        #expect(message.toolCallID == nil)
        #expect(message.toolName == nil)
    }

    @Test func messageWithToolCall() {
        let message = Message(
            role: .assistant,
            content: [.text(TextContent(text: ""))],
            toolCallID: nil,
            toolName: nil
        )
        #expect(message.role == .assistant)
    }

    @Test func messageCodableRoundTrip() throws {
        let original = Message(
            role: .user,
            content: [.text(TextContent(text: "Test message"))]
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Message.self, from: data)
        #expect(original.id == decoded.id)
        #expect(original.role == decoded.role)
        #expect(original.content == decoded.content)
    }

    @Test func providerInfo() {
        let provider = MockProvider(
            name: "mock",
            api: "mock-api",
            modelID: "mock-model"
        )
        #expect(provider.name == "mock")
        #expect(provider.api == "mock-api")
        #expect(provider.modelID == "mock-model")
    }

    @Test func providerStreamEmitsEvents() async throws {
        let provider = MockProvider(
            name: "mock",
            api: "mock-api",
            modelID: "mock-model"
        )
        var events: [StreamEvent] = []
        for try await event in provider.stream(
            model: "mock-model",
            messages: [],
            tools: [],
            options: StreamOptions()
        ) {
            events.append(event)
        }
        #expect(events.count == 2)
        if events.count >= 2 {
            #expect(events[0].description.contains("start"))
            #expect(events[1].description.contains("stop"))
        }
    }

    @Test func providerWithMessages() async throws {
        let provider = MockProvider(
            name: "mock",
            api: "mock-api",
            modelID: "mock-model"
        )
        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "Hello"))])
        ]
        var events: [StreamEvent] = []
        for try await event in provider.stream(
            model: "mock-model",
            messages: messages,
            tools: [],
            options: StreamOptions()
        ) {
            events.append(event)
        }
        #expect(!events.isEmpty)
    }
}

// MARK: - Mock Provider for Testing

final class MockProvider: Provider {
    let name: String
    let api: String
    let modelID: String

    init(name: String, api: String, modelID: String) {
        self.name = name
        self.api = api
        self.modelID = modelID
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}
