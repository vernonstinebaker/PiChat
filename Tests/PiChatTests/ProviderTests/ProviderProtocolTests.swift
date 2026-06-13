import Foundation
@testable import PIChat
import Testing

struct ProviderProtocolTests {
    @Test func streamOptionsDefaultValues() {
        let options = StreamOptions()
        #expect(options.temperature == nil)
        #expect(options.maxTokens == nil)
        #expect(options.thinkingEnabled == false)
        #expect(options.toolChoice == nil)
        #expect(options.visionDisabledModels.isEmpty)
    }

    @Test func streamOptionsCustomValues() {
        let options = StreamOptions(
            temperature: 0.7,
            maxTokens: 4096,
            thinkingEnabled: true,
            toolChoice: .auto
        )
        #expect(options.temperature == 0.7)
        #expect(options.maxTokens == 4096)
        #expect(options.thinkingEnabled == true)
        #expect(options.toolChoice == .auto)
        #expect(options.visionDisabledModels.isEmpty)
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
            modelID: "mock-model"
        )
        #expect(provider.name == "mock")
        #expect(provider.modelID == "mock-model")
    }

    @Test func providerStreamEmitsEvents() async throws {
        let provider = MockProvider(
            name: "mock",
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

// MARK: - Vision support tests

@Suite struct VisionSupportTests {
    @Test func isVisionUnsupportedErrorDetectsApiPhrasing() {
        #expect(isVisionUnsupportedError("This model does not support image input"))
        #expect(isVisionUnsupportedError("this model doesn't support image input"))
        #expect(isVisionUnsupportedError("image input not supported"))
        #expect(isVisionUnsupportedError("no endpoints found that support image input"))
        #expect(isVisionUnsupportedError("vision not supported for this model"))
        #expect(isVisionUnsupportedError("multimodal not supported"))
        #expect(isVisionUnsupportedError("not a multimodal model"))
    }

    @Test func isVisionUnsupportedErrorDetectsImageUrlPhrasing() {
        #expect(isVisionUnsupportedError("message type 'image_url' is not supported for model 'glm-5'"))
        #expect(isVisionUnsupportedError("image_url content type is unsupported"))
    }

    @Test func isVisionUnsupportedErrorDoesNotMatchUnrelated() {
        #expect(!isVisionUnsupportedError("rate limit exceeded"))
        #expect(!isVisionUnsupportedError("authentication failed"))
        #expect(!isVisionUnsupportedError("model not found"))
        #expect(!isVisionUnsupportedError(""))
    }

    @Test func openAIMessageStripsImagesWhenVisionDisabled() {
        let content: [MessageContent] = [
            .text(TextContent(text: "What's in this image?")),
            .image(ImageContent(data: "fakebase64", mimeType: "image/png")),
        ]
        let message = Message(role: .user, content: content)
        let openAIMsg = OpenAIMessage(
            message: message,
            modelID: "glm-4.7-flash",
            visionDisabledModels: ["glm-4.7-flash"]
        )
        guard case let .text(text) = openAIMsg.content else {
            Issue.record("Expected .text content when vision is disabled")
            return
        }
        #expect(text.contains("Image attachment omitted"))
        #expect(text.contains("What's in this image?"))
    }

    @Test func openAIMessageIncludesImagesWhenVisionEnabled() {
        let content: [MessageContent] = [
            .text(TextContent(text: "What's in this image?")),
            .image(ImageContent(data: "fakebase64", mimeType: "image/png")),
        ]
        let message = Message(role: .user, content: content)
        let openAIMsg = OpenAIMessage(
            message: message,
            modelID: "glm-5-vision",
            visionDisabledModels: ["glm-4.7-flash"]
        )
        guard case let .parts(parts) = openAIMsg.content else {
            Issue.record("Expected .parts content when vision is enabled")
            return
        }
        #expect(parts.count == 2)
    }

    @Test func openAIMessageStripsImagesWithEmptyModelID() {
        // When modelID is empty, vision is treated as enabled (no match)
        let content: [MessageContent] = [
            .image(ImageContent(data: "b64", mimeType: "image/jpeg")),
        ]
        let message = Message(role: .user, content: content)
        let openAIMsg = OpenAIMessage(
            message: message,
            modelID: "",
            visionDisabledModels: ["glm-4.7-flash"]
        )
        guard case let .parts(parts) = openAIMsg.content else {
            Issue.record("Expected .parts when modelID is empty")
            return
        }
        #expect(parts.count == 1)
    }
}

// MARK: - OpenAIProvider: double finish_reason regression test

typealias SSEURLProtocol = TestURLProtocol<OpenAIProviderFinishReasonTests>

/// Regression test for the GLM-4.7-Flash (Pattern B) streaming bug:
/// the server emits finish_reason:"tool_calls" in the tool-call chunk, then
/// immediately follows with a trailing empty chunk finish_reason:"stop".
/// The old code overwrote the first reason with "stop", silently dropping
/// all tool calls. This test verifies the fix: "tool_calls" is preserved.
@Suite(.serialized)
struct OpenAIProviderFinishReasonTests {
    private static let sseBody = """
    data: {"object":"chat.completion.chunk","id":"test1","created":1,"model":"m","choices":[{"index":0,"delta":{"content":"I'll look into that."}}]}

    data: {"object":"chat.completion.chunk","id":"test1","created":1,"model":"m","choices":[{"index":0,"delta":{"tool_calls":[{"id":"call_1","function":{"name":"get_weather","arguments":"{\\"city\\":\\"Paris\\"}"}}]},"finish_reason":"tool_calls"}]}

    data: {"object":"chat.completion.chunk","id":"test1","created":1,"model":"m","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}

    data: [DONE]

    """

    private static let patternAStreamingBodyWithoutFinishReason = """
    data: {"object":"chat.completion.chunk","id":"test2","created":1,"model":"m","choices":[{"index":0,"delta":{"role":"assistant","content":""}}]}

    data: {"object":"chat.completion.chunk","id":"test2","created":1,"model":"m","choices":[]}

    data: [DONE]

    """

    private static let patternANonStreamingToolCallBody = """
    {"id":"chatcmpl-test2","object":"chat.completion","created":1,"model":"m","choices":[{"index":0,"finish_reason":"tool_calls","message":{"role":"assistant","tool_calls":[{"id":"call_2","type":"function","function":{"name":"echo","arguments":"{\\"text\\":\\"hello\\"}"}}]}}]}
    """

    private static let partialToolDeltaWithoutFinishReasonBody = """
    data: {"object":"chat.completion.chunk","id":"test3","created":1,"model":"m","choices":[{"index":0,"delta":{"role":"assistant","content":""}}]}

    data: {"object":"chat.completion.chunk","id":"test3","created":1,"model":"m","choices":[{"index":0,"delta":{"tool_calls":[{"id":"call_3","function":{"name":"echo","arguments":"{\\"text\\":\\"hel"}}]}}]}

    data: {"object":"chat.completion.chunk","id":"test3","created":1,"model":"m","choices":[]}

    data: [DONE]

    """

    private static let partialToolDeltaNonStreamingBody = """
    {"id":"chatcmpl-test3","object":"chat.completion","created":1,"model":"m","choices":[{"index":0,"finish_reason":"tool_calls","message":{"role":"assistant","tool_calls":[{"id":"call_3","type":"function","function":{"name":"echo","arguments":"{\\"text\\":\\"hello\\"}"}}]}}]}
    """

    private static let toolCallsFinishWithoutStreamedCallsBody = """
    data: {"object":"chat.completion.chunk","id":"test4","created":1,"model":"m","choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}

    data: [DONE]

    """

    private static let toolCallsFinishWithoutStreamedCallsNonStreamingBody = """
    {"id":"chatcmpl-test4","object":"chat.completion","created":1,"model":"m","choices":[{"index":0,"finish_reason":"tool_calls","message":{"role":"assistant","tool_calls":[{"id":"call_4","type":"function","function":{"name":"read","arguments":"{\\"filePath\\":\\"/tmp/Package.swift\\"}"}}]}}]}
    """

    @Test func openAIProviderAppliesCustomHeadersToRequest() async throws {
        let baseURL = URL(string: "http://mock-host/custom-headers")!
        let url = baseURL.appendingPathComponent("chat/completions")
        SSEURLProtocol.reset()
        SSEURLProtocol.enqueueSSE(url: url, body: """
        data: {"object":"chat.completion.chunk","id":"test-hdr","created":1,"model":"m","choices":[{"index":0,"delta":{"content":"ok"},"finish_reason":"stop"}]}

        data: [DONE]

        """)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SSEURLProtocol.self]

        let provider = OpenAIProvider(
            modelID: "test-model",
            baseURL: baseURL,
            headers: ["X-Custom-Header": "test-value", "X-Another": "123"],
            sessionConfiguration: config
        )

        for try await _ in provider.stream(
            model: "test-model",
            messages: [Message(role: .user, content: [.text(TextContent(text: "hi"))])],
            tools: [],
            options: StreamOptions()
        ) {}

        let capturedHeaders = try #require(SSEURLProtocol.capturedHeader(for: url))
        #expect(capturedHeaders["X-Custom-Header"] == "test-value")
        #expect(capturedHeaders["X-Another"] == "123")
    }

    @Test func assistantToolOnlyMessagesEncodeNullContentInFollowUpRequest() async throws {
        let baseURL = URL(string: "http://mock-host/request-body")!
        let url = baseURL.appendingPathComponent("chat/completions")
        SSEURLProtocol.reset()
        SSEURLProtocol.enqueueSSE(url: url, body: """
        data: {"object":"chat.completion.chunk","id":"test5","created":1,"model":"m","choices":[{"index":0,"delta":{"content":"done"},"finish_reason":"stop"}]}

        data: [DONE]

        """)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SSEURLProtocol.self]

        let provider = OpenAIProvider(
            modelID: "test-model",
            baseURL: baseURL,
            sessionConfiguration: config
        )

        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "Use a tool"))]),
            Message(
                role: .assistant,
                content: [.toolCall(ToolCallBlock(
                    id: "call_1",
                    name: "echo",
                    arguments: ["text": .string("hello")]
                ))]
            ),
            Message(
                role: .tool,
                content: [.text(TextContent(text: "Echo: hello"))],
                toolCallID: "call_1",
                toolName: "echo"
            )
        ]

        for try await _ in provider.stream(
            model: "test-model",
            messages: messages,
            tools: [ToolDefinition(
                name: "echo",
                description: "Echo text",
                inputSchema: ["type": .string("object"), "properties": .object([:]), "required": .array([])]
            )],
            options: StreamOptions()
        ) {}

        let requestBody = try #require(SSEURLProtocol.capturedRequestBody(for: url))
        let jsonObject = try #require(try JSONSerialization.jsonObject(with: Data(requestBody.utf8)) as? [String: Any])
        let jsonMessages = try #require(jsonObject["messages"] as? [[String: Any]])
        let assistantMessage = try #require(jsonMessages.first(where: { ($0["role"] as? String) == "assistant" }))

        #expect(assistantMessage["content"] is NSNull)
        let toolCalls = try #require(assistantMessage["tool_calls"] as? [[String: Any]])
        #expect(toolCalls.count == 1)
    }

    @Test
    func `malformed historical tool calls are dropped from follow up request`() async throws {
        let baseURL = try #require(URL(string: "http://mock-host/malformed-tool-history"))
        let url = baseURL.appendingPathComponent("chat/completions")
        SSEURLProtocol.reset()
        SSEURLProtocol.enqueueSSE(url: url, body: """
        data: {"object":"chat.completion.chunk","id":"test-malformed","created":1,"model":"m","choices":[{"index":0,"delta":{"content":"ok"},"finish_reason":"stop"}]}

        data: [DONE]

        """)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SSEURLProtocol.self]

        let provider = OpenAIProvider(
            modelID: "test-model",
            baseURL: baseURL,
            sessionConfiguration: config
        )

        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "Continue"))]),
            Message(
                role: .assistant,
                content: [
                    .toolCall(ToolCallBlock(
                        id: "call_valid",
                        name: "echo",
                        arguments: ["text": .string("hello")]
                    )),
                    .toolCall(ToolCallBlock(
                        id: "call_invalid",
                        name: "",
                        arguments: ["text": .string("bad")]
                    ))
                ]
            ),
            Message(
                role: .tool,
                content: [.text(TextContent(text: "bad"))],
                toolCallID: "call_invalid",
                toolName: nil
            ),
            Message(
                role: .tool,
                content: [.text(TextContent(text: "hello"))],
                toolCallID: "call_valid",
                toolName: "echo"
            ),
            Message(
                role: .assistant,
                content: [.toolCall(ToolCallBlock(id: "call_empty", name: "", arguments: [:]))]
            )
        ]

        for try await _ in provider.stream(
            model: "test-model",
            messages: messages,
            tools: [ToolDefinition(
                name: "echo",
                description: "Echo text",
                inputSchema: [
                    "type": .string("object"),
                    "properties": .object([:]),
                    "required": .array([]),
                ]
            )],
            options: StreamOptions()
        ) {}

        let requestBody = try #require(SSEURLProtocol.capturedRequestBody(for: url))
        let jsonObject = try #require(try JSONSerialization.jsonObject(with: Data(requestBody.utf8)) as? [String: Any])
        let jsonMessages = try #require(jsonObject["messages"] as? [[String: Any]])
        let assistantMessages = jsonMessages.filter { ($0["role"] as? String) == "assistant" }
        let toolMessages = jsonMessages.filter { ($0["role"] as? String) == "tool" }

        #expect(assistantMessages.count == 1)
        let toolCalls = try #require(assistantMessages.first?["tool_calls"] as? [[String: Any]])
        #expect(toolCalls.count == 1)
        #expect(toolCalls.first?["id"] as? String == "call_valid")
        let function = try #require(toolCalls.first?["function"] as? [String: Any])
        #expect(function["name"] as? String == "echo")
        #expect(toolMessages.count == 1)
        #expect(toolMessages.first?["tool_call_id"] as? String == "call_valid")
    }

    @Test func openAIProviderNormalizesEmptyToolSchemaToObjectParameters() async throws {
        let baseURL = URL(string: "http://mock-host/openai-empty-tool-schema")!
        let url = baseURL.appendingPathComponent("chat/completions")
        SSEURLProtocol.reset()
        SSEURLProtocol.enqueueSSE(url: url, body: """
        data: {"object":"chat.completion.chunk","id":"test-empty","created":1,"model":"m","choices":[{"index":0,"delta":{"content":"ok"},"finish_reason":"stop"}]}

        data: [DONE]

        """)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SSEURLProtocol.self]

        let provider = OpenAIProvider(
            modelID: "test-model",
            baseURL: baseURL,
            sessionConfiguration: config
        )

        for try await _ in provider.stream(
            model: "test-model",
            messages: [Message(role: .user, content: [.text(TextContent(text: "List my Vikunja projects"))])],
            tools: [ToolDefinition(name: "vikunja_list_projects", description: "List projects")],
            options: StreamOptions()
        ) {}

        let requestBody = try #require(SSEURLProtocol.capturedRequestBody(for: url))
        let jsonObject = try #require(try JSONSerialization.jsonObject(with: Data(requestBody.utf8)) as? [String: Any])
        let jsonTools = try #require(jsonObject["tools"] as? [[String: Any]])
        let firstTool = try #require(jsonTools.first)
        let function = try #require(firstTool["function"] as? [String: Any])
        let parameters = try #require(function["parameters"] as? [String: Any])

        #expect(parameters["type"] as? String == "object")
        #expect((parameters["properties"] as? [String: Any])?.isEmpty == true)
        #expect((parameters["required"] as? [Any])?.isEmpty == true)
    }

    @Test func toolCallsNotDroppedByTrailingStopChunk() async throws {
        let baseURL = URL(string: "http://mock-host/trailing-stop")!
        let url = baseURL.appendingPathComponent("chat/completions")
        SSEURLProtocol.reset()
        SSEURLProtocol.enqueueSSE(url: url, body: Self.sseBody)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SSEURLProtocol.self]

        let provider = OpenAIProvider(
            modelID: "test-model",
            baseURL: baseURL,
            sessionConfiguration: config
        )

        var toolCallStarted = false
        var toolCallArgs = ""
        var finishReason: FinishReason?

        for try await event in provider.stream(
            model: "test-model",
            messages: [Message(role: .user, content: [.text(TextContent(text: "weather?"))])],
            tools: [ToolDefinition(
                name: "get_weather",
                description: "Get weather",
                inputSchema: ["type": .string("object"), "properties": .object([:]), "required": .array([])]
            )],
            options: StreamOptions()
        ) {
            switch event {
            case .toolCallStart: toolCallStarted = true
            case let .toolCallDelta(delta): toolCallArgs += delta
            case let .done(reason): finishReason = reason
            default: break
            }
        }

        #expect(toolCallStarted, "Tool call should have been emitted despite trailing stop chunk")
        #expect(toolCallArgs.contains("Paris"), "Tool call arguments should be present")
        #expect(finishReason == .toolCalls, "Finish reason should be toolCalls, not overwritten by trailing stop")
    }

    @Test func fallsBackToNonStreamingToolCallsWhenStreamingEndsEmpty() async throws {
        let baseURL = URL(string: "http://mock-host/pattern-a-empty")!
        let url = baseURL.appendingPathComponent("chat/completions")
        SSEURLProtocol.reset()
        SSEURLProtocol.enqueueSSE(url: url, body: Self.patternAStreamingBodyWithoutFinishReason)
        SSEURLProtocol.enqueueJSON(url: url, body: Self.patternANonStreamingToolCallBody)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SSEURLProtocol.self]

        let provider = OpenAIProvider(
            modelID: "test-model",
            baseURL: baseURL,
            sessionConfiguration: config
        )

        var toolCallStarted = false
        var toolCallArgs = ""
        var finishReason: FinishReason?

        for try await event in provider.stream(
            model: "test-model",
            messages: [Message(role: .user, content: [.text(TextContent(text: "use echo"))])],
            tools: [ToolDefinition(
                name: "echo",
                description: "Echo text",
                inputSchema: ["type": .string("object"), "properties": .object([:]), "required": .array([])]
            )],
            options: StreamOptions()
        ) {
            switch event {
            case .toolCallStart: toolCallStarted = true
            case let .toolCallDelta(delta): toolCallArgs += delta
            case let .done(reason): finishReason = reason
            default: break
            }
        }

        #expect(toolCallStarted, "Fallback should emit tool call when streaming returns no usable chunks")
        #expect(toolCallArgs.contains("hello"), "Fallback tool call arguments should be present")
        #expect(finishReason == .toolCalls, "Fallback should convert the empty stream into toolCalls completion")
    }

    @Test func fallsBackToNonStreamingToolCallsWhenToolDeltaIsPartialAndNoFinishReasonArrives() async throws {
        let baseURL = URL(string: "http://mock-host/pattern-a-partial")!
        let url = baseURL.appendingPathComponent("chat/completions")
        SSEURLProtocol.reset()
        SSEURLProtocol.enqueueSSE(url: url, body: Self.partialToolDeltaWithoutFinishReasonBody)
        SSEURLProtocol.enqueueJSON(url: url, body: Self.partialToolDeltaNonStreamingBody)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SSEURLProtocol.self]

        let provider = OpenAIProvider(
            modelID: "test-model",
            baseURL: baseURL,
            sessionConfiguration: config
        )

        var toolCallStarted = false
        var toolCallStartCount = 0
        var toolCallArgs = ""
        var finishReason: FinishReason?

        for try await event in provider.stream(
            model: "test-model",
            messages: [Message(role: .user, content: [.text(TextContent(text: "use echo"))])],
            tools: [ToolDefinition(
                name: "echo",
                description: "Echo text",
                inputSchema: ["type": .string("object"), "properties": .object([:]), "required": .array([])]
            )],
            options: StreamOptions()
        ) {
            switch event {
            case .toolCallStart:
                toolCallStarted = true
                toolCallStartCount += 1
            case let .toolCallDelta(delta): toolCallArgs += delta
            case let .done(reason): finishReason = reason
            default: break
            }
        }

        #expect(toolCallStarted, "Partial streamed tool delta should still trigger fallback tool emission")
        #expect(toolCallStartCount == 1, "Fallback should emit exactly one resolved tool call")
        #expect(toolCallArgs == #"{"text":"hello"}"#, "Fallback should replace partial streamed args with complete non-streaming args")
        #expect(finishReason == .toolCalls, "Missing finish_reason after partial tool delta should still end as toolCalls")
    }

    @Test func fallsBackToNonStreamingToolCallsWhenFinishReasonIsToolCallsButNoCallsWereStreamed() async throws {
        let baseURL = URL(string: "http://mock-host/tool-calls-no-deltas")!
        let url = baseURL.appendingPathComponent("chat/completions")
        SSEURLProtocol.reset()
        SSEURLProtocol.enqueueSSE(url: url, body: Self.toolCallsFinishWithoutStreamedCallsBody)
        SSEURLProtocol.enqueueJSON(url: url, body: Self.toolCallsFinishWithoutStreamedCallsNonStreamingBody)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SSEURLProtocol.self]

        let provider = OpenAIProvider(
            modelID: "test-model",
            baseURL: baseURL,
            sessionConfiguration: config
        )

        var toolCallStarted = false
        var toolCallArgs = ""
        var finishReason: FinishReason?

        for try await event in provider.stream(
            model: "test-model",
            messages: [Message(role: .user, content: [.text(TextContent(text: "use read"))])],
            tools: [ToolDefinition(
                name: "read",
                description: "Read file",
                inputSchema: ["type": .string("object"), "properties": .object([:]), "required": .array([])]
            )],
            options: StreamOptions()
        ) {
            switch event {
            case .toolCallStart: toolCallStarted = true
            case let .toolCallDelta(delta): toolCallArgs += delta
            case let .done(reason): finishReason = reason
            default: break
            }
        }

        #expect(toolCallStarted, "tool_calls finish without streamed deltas should still fallback to non-streaming tool calls")
        #expect(toolCallArgs.contains("/tmp/Package.swift"), "Fallback should recover tool arguments from non-streaming response")
        #expect(finishReason == .toolCalls, "Recovered tool-calls finish should stay as toolCalls")
    }
}
