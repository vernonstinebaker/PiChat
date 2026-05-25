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
        #expect(options.headers.isEmpty)
    }

    @Test func streamOptionsCustomValues() {
        let options = StreamOptions(
            temperature: 0.7,
            maxTokens: 4096,
            thinkingEnabled: true,
            toolChoice: .auto,
            headers: ["X-Custom": "value"]
        )
        #expect(options.temperature == 0.7)
        #expect(options.maxTokens == 4096)
        #expect(options.thinkingEnabled == true)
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

    @Test func openAICompatibleProviderAddsBearerHeaderWhenTokenPresent() async throws {
        let baseURL = URL(string: "http://mock-host/auth")!
        let endpoint = baseURL.appendingPathComponent("chat/completions").absoluteString
        MockSSEURLProtocol.streamingBodies[endpoint] = """
        data: {"choices":[{"delta":{"content":"ok"},"finish_reason":"stop"}]}

        data: [DONE]

        """
        MockSSEURLProtocol.nonStreamingBodies[endpoint] = nil
        MockSSEURLProtocol.capturedHeaders = [:]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSSEURLProtocol.self]

        let provider = OpenAICompatibleProvider(
            baseURL: baseURL,
            authToken: "secret-token",
            sessionConfiguration: config
        )

        let request = ChatCompletionRequest(
            model: "test-model",
            messages: [ChatMessage(role: "user", content: "Hello")],
            stream: true
        )

        for try await _ in provider.stream(request) {}

        #expect(MockSSEURLProtocol.capturedHeaders[endpoint]?["Authorization"] == "Bearer secret-token")
    }

    @Test func openAICompatibleProviderNormalizesPhiStartOnlyThinkTagIntoReasoning() async throws {
        let baseURL = URL(string: "http://mock-host/phi-think")!
        let endpoint = baseURL.appendingPathComponent("chat/completions").absoluteString
        MockSSEURLProtocol.streamingBodies[endpoint] = """
        data: {"choices":[{"delta":{"content":"<think>Planning the response"}}]}

        data: {"choices":[{"delta":{},"finish_reason":"stop"}]}

        data: [DONE]

        """
        MockSSEURLProtocol.nonStreamingBodies[endpoint] = nil
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSSEURLProtocol.self]

        let provider = OpenAICompatibleProvider(
            baseURL: baseURL,
            sessionConfiguration: config
        )

        let request = ChatCompletionRequest(
            model: "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit",
            messages: [ChatMessage(role: "user", content: "Hello")],
            stream: true
        )

        var reasoning = ""
        var content = ""
        for try await chunk in provider.stream(request) {
            reasoning += chunk.deltaReasoning ?? ""
            content += chunk.deltaContent ?? ""
        }

        #expect(reasoning == "Planning the response")
        #expect(content.isEmpty)
    }

    @Test func openAICompatibleProviderLeavesNonPhiThinkTagsInContent() async throws {
        let baseURL = URL(string: "http://mock-host/compat-think")!
        let endpoint = baseURL.appendingPathComponent("chat/completions").absoluteString
        MockSSEURLProtocol.streamingBodies[endpoint] = """
        data: {"choices":[{"delta":{"content":"<think>Planning the response"}}]}

        data: {"choices":[{"delta":{},"finish_reason":"stop"}]}

        data: [DONE]

        """
        MockSSEURLProtocol.nonStreamingBodies[endpoint] = nil
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSSEURLProtocol.self]

        let provider = OpenAICompatibleProvider(
            baseURL: baseURL,
            sessionConfiguration: config
        )

        let request = ChatCompletionRequest(
            model: "meta-llama/Llama-3-8B-Instruct",
            messages: [ChatMessage(role: "user", content: "Hello")],
            stream: true
        )

        var reasoning = ""
        var content = ""
        for try await chunk in provider.stream(request) {
            reasoning += chunk.deltaReasoning ?? ""
            content += chunk.deltaContent ?? ""
        }

        #expect(reasoning.isEmpty)
        #expect(content == "<think>Planning the response")
    }

    @Test func openAICompatibleProviderNormalizesEmptyToolSchemaToObjectParameters() async throws {
        let baseURL = URL(string: "http://mock-host/empty-tool-schema")!
        let endpoint = baseURL.appendingPathComponent("chat/completions").absoluteString
        MockSSEURLProtocol.streamingBodies[endpoint] = """
        data: {"choices":[{"delta":{"content":"ok"},"finish_reason":"stop"}]}

        data: [DONE]

        """
        MockSSEURLProtocol.nonStreamingBodies[endpoint] = nil
        MockSSEURLProtocol.capturedRequestBodies = [:]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSSEURLProtocol.self]

        let provider = OpenAICompatibleProvider(
            baseURL: baseURL,
            sessionConfiguration: config
        )

        let request = ChatCompletionRequest(
            model: "test-model",
            messages: [ChatMessage(role: "user", content: "List my Vikunja projects")],
            stream: true,
            tools: [ToolDefinition(name: "vikunja_list_projects", description: "List projects")]
        )

        for try await _ in provider.stream(request) {}

        let requestBody = try #require(MockSSEURLProtocol.capturedRequestBodies[endpoint])
        let jsonObject = try #require(try JSONSerialization.jsonObject(with: Data(requestBody.utf8)) as? [String: Any])
        let jsonTools = try #require(jsonObject["tools"] as? [[String: Any]])
        let function = try #require(jsonTools.first?["function"] as? [String: Any])
        let parameters = try #require(function["parameters"] as? [String: Any])

        #expect(parameters["type"] as? String == "object")
        #expect((parameters["properties"] as? [String: Any])?.isEmpty == true)
        #expect((parameters["required"] as? [Any])?.isEmpty == true)
    }

}

// MARK: - OpenAIProvider: double finish_reason regression test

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

    @Test func assistantToolOnlyMessagesEncodeNullContentInFollowUpRequest() async throws {
        let baseURL = URL(string: "http://mock-host/request-body")!
        let endpoint = baseURL.appendingPathComponent("chat/completions").absoluteString
        MockSSEURLProtocol.streamingBodies[endpoint] = """
        data: {"object":"chat.completion.chunk","id":"test5","created":1,"model":"m","choices":[{"index":0,"delta":{"content":"done"},"finish_reason":"stop"}]}

        data: [DONE]

        """
        MockSSEURLProtocol.nonStreamingBodies[endpoint] = nil
        MockSSEURLProtocol.capturedRequestBodies = [:]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSSEURLProtocol.self]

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

        let requestBody = try #require(MockSSEURLProtocol.capturedRequestBodies[endpoint])
        let jsonObject = try #require(try JSONSerialization.jsonObject(with: Data(requestBody.utf8)) as? [String: Any])
        let jsonMessages = try #require(jsonObject["messages"] as? [[String: Any]])
        let assistantMessage = try #require(jsonMessages.first(where: { ($0["role"] as? String) == "assistant" }))

        #expect(assistantMessage["content"] is NSNull)
        let toolCalls = try #require(assistantMessage["tool_calls"] as? [[String: Any]])
        #expect(toolCalls.count == 1)
    }

    @Test func openAIProviderNormalizesEmptyToolSchemaToObjectParameters() async throws {
        let baseURL = URL(string: "http://mock-host/openai-empty-tool-schema")!
        let endpoint = baseURL.appendingPathComponent("chat/completions").absoluteString
        MockSSEURLProtocol.streamingBodies[endpoint] = """
        data: {"object":"chat.completion.chunk","id":"test-empty","created":1,"model":"m","choices":[{"index":0,"delta":{"content":"ok"},"finish_reason":"stop"}]}

        data: [DONE]

        """
        MockSSEURLProtocol.nonStreamingBodies[endpoint] = nil
        MockSSEURLProtocol.capturedRequestBodies = [:]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSSEURLProtocol.self]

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

        let requestBody = try #require(MockSSEURLProtocol.capturedRequestBodies[endpoint])
        let jsonObject = try #require(try JSONSerialization.jsonObject(with: Data(requestBody.utf8)) as? [String: Any])
        let jsonTools = try #require(jsonObject["tools"] as? [[String: Any]])
        let function = try #require(jsonTools.first?["function"] as? [String: Any])
        let parameters = try #require(function["parameters"] as? [String: Any])

        #expect(parameters["type"] as? String == "object")
        #expect((parameters["properties"] as? [String: Any])?.isEmpty == true)
        #expect((parameters["required"] as? [Any])?.isEmpty == true)
    }

    @Test func toolCallsNotDroppedByTrailingStopChunk() async throws {
        let baseURL = URL(string: "http://mock-host/trailing-stop")!
        MockSSEURLProtocol.streamingBodies[baseURL.appendingPathComponent("chat/completions").absoluteString] = Self.sseBody
        MockSSEURLProtocol.nonStreamingBodies[baseURL.appendingPathComponent("chat/completions").absoluteString] = nil
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSSEURLProtocol.self]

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
        MockSSEURLProtocol.streamingBodies[baseURL.appendingPathComponent("chat/completions").absoluteString] = Self.patternAStreamingBodyWithoutFinishReason
        MockSSEURLProtocol.nonStreamingBodies[baseURL.appendingPathComponent("chat/completions").absoluteString] = Self.patternANonStreamingToolCallBody
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSSEURLProtocol.self]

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
        MockSSEURLProtocol.streamingBodies[baseURL.appendingPathComponent("chat/completions").absoluteString] = Self.partialToolDeltaWithoutFinishReasonBody
        MockSSEURLProtocol.nonStreamingBodies[baseURL.appendingPathComponent("chat/completions").absoluteString] = Self.partialToolDeltaNonStreamingBody
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSSEURLProtocol.self]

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
        MockSSEURLProtocol.streamingBodies[baseURL.appendingPathComponent("chat/completions").absoluteString] = Self.toolCallsFinishWithoutStreamedCallsBody
        MockSSEURLProtocol.nonStreamingBodies[baseURL.appendingPathComponent("chat/completions").absoluteString] = Self.toolCallsFinishWithoutStreamedCallsNonStreamingBody
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSSEURLProtocol.self]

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

// MARK: - Mock URLProtocol for OpenAIProvider tests

/// Injects a canned SSE response body into URLSession without a real network.
private final class MockSSEURLProtocol: URLProtocol {
    // nonisolated(unsafe): test-only maps keyed by absolute URL so parallel tests do not bleed state.
    nonisolated(unsafe) static var streamingBodies: [String: String] = [:]
    nonisolated(unsafe) static var nonStreamingBodies: [String: String?] = [:]
    nonisolated(unsafe) static var capturedRequestBodies: [String: String] = [:]
    nonisolated(unsafe) static var capturedHeaders: [String: [String: String]] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let accept = request.value(forHTTPHeaderField: "Accept") ?? ""
        let isNonStreaming = accept == "application/json"
        let key = request.url!.absoluteString
        if let bodyString = requestBodyString() {
            MockSSEURLProtocol.capturedRequestBodies[key] = bodyString
        }
        MockSSEURLProtocol.capturedHeaders[key] = request.allHTTPHeaderFields ?? [:]
        let body = if isNonStreaming, let nonStreaming = MockSSEURLProtocol.nonStreamingBodies[key] ?? nil {
            nonStreaming
        } else {
            MockSSEURLProtocol.streamingBodies[key] ?? ""
        }
        let contentType = isNonStreaming ? "application/json" : "text/event-stream"
        let data = Data(body.utf8)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": contentType]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private func requestBodyString() -> String? {
        if let body = request.httpBody {
            return String(data: body, encoding: .utf8)
        }

        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }

        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }

        var data = Data()
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }

        guard !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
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
