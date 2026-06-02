import Foundation

// MARK: - Provider-aware timeout resolution

/// Default request timeout for remote (cloud) providers, in seconds.
public let DEFAULT_REMOTE_REQUEST_TIMEOUT: TimeInterval = 60
/// Default request timeout for local providers (Ollama, LM Studio, etc.), in seconds.
public let DEFAULT_LOCAL_REQUEST_TIMEOUT: TimeInterval = 600

/// Returns `true` when the URL targets a local/loopback inference server.
public func isLocalProviderURL(_ url: URL) -> Bool {
    guard let host = url.host?.lowercased() else { return false }
    return host == "localhost"
        || host == "127.0.0.1"
        || host.hasPrefix("127.")
        || host == "::1"
        || host == "0.0.0.0"
}

/// Resolve the appropriate request timeout for a provider base URL.
public func resolveProviderRequestTimeout(baseURL: URL) -> TimeInterval {
    isLocalProviderURL(baseURL) ? DEFAULT_LOCAL_REQUEST_TIMEOUT : DEFAULT_REMOTE_REQUEST_TIMEOUT
}

// MARK: - OpenAI Provider

public final class OpenAIProvider: Provider {
    public let name: String
    public let api: String
    public let modelID: String
    public let baseURL: URL
    public let authToken: String?

    private let session: URLSession
    private let timeoutInterval: TimeInterval

    private struct ChunkStreamState {
        var finishReason: String?
        var usage: RawUsage?
        var sawContentDelta = false
        var sawReasoningDelta = false
        var sawToolCallDelta = false
    }

    public init(
        name: String = "openai",
        api: String = "openai-completions",
        modelID: String,
        baseURL: URL,
        authToken: String? = nil,
        timeoutIntervalForRequest: TimeInterval? = nil,
        timeoutIntervalForResource: TimeInterval = 300,
        sessionConfiguration: URLSessionConfiguration? = nil
    ) {
        self.name = name
        self.api = api
        self.modelID = modelID
        self.baseURL = baseURL
        self.authToken = authToken
        let resolvedTimeout = timeoutIntervalForRequest ?? resolveProviderRequestTimeout(baseURL: baseURL)
        timeoutInterval = resolvedTimeout
        let config = sessionConfiguration ?? {
            let c = URLSessionConfiguration.default
            c.timeoutIntervalForRequest = resolvedTimeout
            c.timeoutIntervalForResource = timeoutIntervalForResource
            return c
        }()
        session = URLSession(configuration: config)
    }

    public func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try buildRequest(
                        model: model,
                        messages: messages,
                        tools: tools,
                        options: options
                    )
                    let (bytes, response) = try await session.bytes(for: request)

                    guard let http = response as? HTTPURLResponse else {
                        continuation.finish(throwing: ProviderError.noConnection)
                        return
                    }

                    guard (200 ... 299).contains(http.statusCode) else {
                        var body = ""
                        for try await line in bytes.lines {
                            body += line
                        }
                        continuation.finish(throwing: ProviderError.httpError(
                            statusCode: http.statusCode,
                            message: body
                        ))
                        return
                    }

                    var toolAccumulator = ToolCallAccumulator()
                    var streamState = ChunkStreamState()
                    var resolvedToolCalls: [AccumulatedToolCall]?
                    var normalizer = ThinkTagStreamNormalizer(modelID: model)

                    var byteBuffer: [UInt8] = []
                    var lineBuffer = ""
                    var sseBuffer = ""

                    outerLoop: for try await byte in bytes {
                        if Task.isCancelled { break }

                        if byte == UInt8(ascii: "\n") {
                            if let line = String(bytes: byteBuffer, encoding: .utf8) {
                                lineBuffer = line
                            }
                            byteBuffer = []

                            if lineBuffer.hasPrefix("data: ") {
                                let rawData = String(lineBuffer.dropFirst(6))
                                let data = rawData.hasSuffix("\r") ? String(rawData.dropLast()) : rawData
                                if data == "[DONE]" {
                                    break outerLoop
                                }
                            }

                            if lineBuffer.isEmpty {
                                if sseBuffer.hasPrefix("data: ") {
                                    let rawData = String(sseBuffer.dropFirst(6))
                                    sseBuffer = ""
                                    // Strip CRLF in case the server uses \r\n line endings.
                                    let data = rawData.hasSuffix("\r") ? String(rawData.dropLast()) : rawData
                                    if data == "[DONE]" {
                                        break outerLoop
                                    }
                                    processChunk(
                                        data: data,
                                        accumulator: &toolAccumulator,
                                        streamState: &streamState,
                                        normalizer: &normalizer,
                                        continuation: continuation
                                    )
                                }
                                sseBuffer = ""
                            } else {
                                sseBuffer = lineBuffer
                                lineBuffer = ""
                            }
                        } else {
                            byteBuffer.append(byte)
                        }
                    }

                    // Handle any trailing buffered chunk (stream ended without final newline)
                    if !byteBuffer.isEmpty, let line = String(bytes: byteBuffer, encoding: .utf8) {
                        sseBuffer = line
                    }
                    if sseBuffer.hasPrefix("data: ") {
                        let rawData = String(sseBuffer.dropFirst(6))
                        let data = rawData.hasSuffix("\r") ? String(rawData.dropLast()) : rawData
                        if data != "[DONE]" {
                            processChunk(
                                data: data,
                                accumulator: &toolAccumulator,
                                streamState: &streamState,
                                normalizer: &normalizer,
                                continuation: continuation
                            )
                        }
                    }

                    for emission in normalizer.finish() {
                        yield(emission, streamState: &streamState, continuation: continuation)
                    }

                    let streamedCalls = toolAccumulator.finalize()
                    let shouldTryPatternAFallback = !tools.isEmpty
                        && effectiveFallbackNeeded(
                            finishReason: streamState.finishReason,
                            streamedCalls: streamedCalls,
                            sawContentDelta: streamState.sawContentDelta,
                            sawReasoningDelta: streamState.sawReasoningDelta,
                            sawToolCallDelta: streamState.sawToolCallDelta
                        )

                    if
                        shouldTryPatternAFallback,
                        let fallbackCalls = await fetchNonStreamingToolCalls(
                            model: model,
                            messages: messages,
                            tools: tools,
                            options: options
                        ), !fallbackCalls.isEmpty
                    {
                        streamState.finishReason = "tool_calls"
                        resolvedToolCalls = fallbackCalls
                    }

                    // Post-stream finalization: emit tool calls + usage + done.
                    // Using "stop" as default in the unlikely event finish_reason was never sent.
                    let effectiveFinishReason = streamState.finishReason ?? "stop"

                    if effectiveFinishReason == "tool_calls" {
                        var calls = resolvedToolCalls ?? toolAccumulator.finalize()
                        // Pattern A models (MiniMax, Kimi, GLM-5.1, etc.) stream empty
                        // arguments and send complete args only in non-streaming mode.
                        if resolvedToolCalls == nil, calls.contains(where: \.argumentsJSON.isEmpty) {
                            if
                                let fallbackCalls = await fetchNonStreamingToolCalls(
                                    model: model,
                                    messages: messages,
                                    tools: tools,
                                    options: options
                                )
                            {
                                calls = fallbackCalls
                            }
                        }
                        for call in calls {
                            continuation.yield(.toolCallStart(id: call.id, name: call.name))
                            continuation.yield(.toolCallDelta(delta: call.argumentsJSON))
                            continuation.yield(.toolCallEnd)
                        }
                    }

                    if let usage = streamState.usage {
                        continuation.yield(.usage(ChatUsage(
                            promptTokens: usage.promptTokens,
                            completionTokens: usage.completionTokens ?? 0,
                            totalTokens: usage.totalTokens
                        )))
                    }

                    let reason: FinishReason = switch effectiveFinishReason {
                    case "stop": .stop
                    case "length": .length
                    case "tool_calls": .toolCalls
                    case "content_filter": .contentFilter
                    case "error": .error
                    default: .stop
                    }
                    continuation.yield(.done(finishReason: reason))
                    continuation.finish()
                } catch {
                    if !(error is CancellationError) {
                        continuation.finish(throwing: error)
                    } else {
                        continuation.finish()
                    }
                }
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    // MARK: - Request building

    private func buildRequest(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions,
        isStreaming: Bool = true
    ) throws -> URLRequest {
        let url = baseURL.appendingPathComponent("chat/completions")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // Per-request timeout so each agent turn gets a fresh countdown.
        request.timeoutInterval = timeoutInterval
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if isStreaming {
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        } else {
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        }

        if let token = authToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        for (key, value) in options.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        let body = OpenAIRequestBody(
            model: model,
            messages: messages,
            tools: tools,
            options: options,
            visionDisabledModels: options.visionDisabledModels,
            stream: isStreaming
        )
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    // MARK: - Non-streaming fallback (Pattern A models)

    /// Makes a non-streaming request and returns complete tool call arguments.
    /// Used when streaming produces empty `arguments` (Pattern A providers).
    private func fetchNonStreamingToolCalls(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) async -> [AccumulatedToolCall]? {
        guard
            let request = try? buildRequest(
                model: model,
                messages: messages,
                tools: tools,
                options: options,
                isStreaming: false
            ) else { return nil }

        // Some providers do not fully tear down the SSE connection before [DONE]. If we reuse the
        // same URLSession for the rescue request, the non-streaming fallback can stall behind the
        // still-open streaming connection and silently fail the tool-call recovery path.
        let fallbackSession = URLSession(configuration: session.configuration)
        defer { fallbackSession.finishTasksAndInvalidate() }

        guard let (data, response) = try? await fallbackSession.data(for: request) else { return nil }
        guard
            let http = response as? HTTPURLResponse,
            (200 ... 299).contains(http.statusCode) else { return nil }

        guard
            let completion = try? JSONDecoder().decode(NonStreamingCompletionResponse.self, from: data),
            let toolCalls = completion.choices?.first?.message.toolCalls,
            !toolCalls.isEmpty else { return nil }

        return toolCalls.map { tc in
            AccumulatedToolCall(id: tc.id, name: tc.function.name, argumentsJSON: tc.function.arguments)
        }
    }

    // MARK: - Chunk processing

    private func processChunk(
        data: String,
        accumulator: inout ToolCallAccumulator,
        streamState: inout ChunkStreamState,
        normalizer: inout ThinkTagStreamNormalizer,
        continuation: AsyncThrowingStream<StreamEvent, Error>.Continuation
    ) {
        guard let raw = data.data(using: .utf8) else { return }

        if let errorResp = try? JSONDecoder().decode(StreamErrorResponse.self, from: raw) {
            continuation.yield(.error(ProviderError.apiError(errorResp.error.message)))
            continuation.finish()
            return
        }

        guard let chunk = try? JSONDecoder().decode(CompletionChunk.self, from: raw) else { return }
        guard let choice = chunk.choices?.first else { return }

        let delta = choice.delta

        if let reasoning = delta.reasoning {
            if !reasoning.isEmpty {
                streamState.sawReasoningDelta = true
            }
            continuation.yield(.thinkingDelta(reasoning))
        }

        // Guard against empty-string content deltas (some providers send content: "" in every chunk)
        let normalizedContent = normalizer.ingest(content: delta.content)
        for emission in normalizedContent {
            yield(emission, streamState: &streamState, continuation: continuation)
        }

        if let toolCallDeltas = delta.toolCalls {
            if !toolCallDeltas.isEmpty {
                streamState.sawToolCallDelta = true
            }
            for tcDelta in toolCallDeltas {
                accumulator.update(from: tcDelta)
            }
        }

        if let finishReason = choice.finishReason {
            // Store for post-stream finalization; do not emit tool calls or .done here
            // because Pattern A fallback requires an async network call.
            // Don't overwrite a definitive "tool_calls" reason with a trailing "stop"
            // chunk — some servers (e.g. llmserverplus/GLM) emit an extra empty chunk
            // with finish_reason:"stop" immediately after the tool_calls chunk.
            if streamState.finishReason == nil || finishReason != "stop" {
                streamState.finishReason = finishReason
            }
            if let usage = chunk.usage {
                streamState.usage = usage
            }
        }
    }

    private func yield(
        _ emission: ThinkTagStreamNormalizer.Emission,
        streamState: inout ChunkStreamState,
        continuation: AsyncThrowingStream<StreamEvent, Error>.Continuation
    ) {
        switch emission {
        case let .reasoning(text):
            guard !text.isEmpty else { return }
            streamState.sawReasoningDelta = true
            continuation.yield(.thinkingDelta(text))
        case let .content(text):
            guard !text.isEmpty else { return }
            streamState.sawContentDelta = true
            continuation.yield(.textDelta(text))
        }
    }
}

private func effectiveFallbackNeeded(
    finishReason: String?,
    streamedCalls: [AccumulatedToolCall],
    sawContentDelta: Bool,
    sawReasoningDelta: Bool,
    sawToolCallDelta: Bool
) -> Bool {
    if finishReason == "tool_calls" {
        return streamedCalls.isEmpty || streamedCalls.contains(where: \.argumentsJSON.isEmpty)
    }

    if !sawToolCallDelta {
        return finishReason == nil && !sawReasoningDelta && !sawContentDelta
    }

    return finishReason == nil || streamedCalls.contains(where: { !$0.argumentsJSON.hasSuffix("}") })
}

// MARK: - Tool Call Accumulator

private struct AccumulatedToolCall {
    var id: String
    var name: String
    var argumentsJSON: String
}

private struct ToolCallAccumulator {
    private var calls: [String: AccumulatedToolCall] = [:]
    private var orderedIds: [String] = []

    mutating func update(from delta: ToolCallDelta) {
        // id is always present on every model tested; use empty string as last-resort key
        let key = delta.id ?? ""
        if var call = calls[key] {
            if let name = delta.function?.name, !name.isEmpty, call.name.isEmpty { call.name = name }
            if let args = delta.function?.arguments { call.argumentsJSON += args }
            calls[key] = call
        } else {
            orderedIds.append(key)
            calls[key] = AccumulatedToolCall(
                id: delta.id ?? "",
                name: delta.function?.name ?? "",
                argumentsJSON: delta.function?.arguments ?? ""
            )
        }
    }

    func finalize() -> [AccumulatedToolCall] {
        orderedIds.compactMap { calls[$0] }
    }
}

// MARK: - Request Types

private struct OpenAIRequestBody: Encodable {
    let model: String
    let messages: [OpenAIMessage]
    let maxTokens: Int?
    let temperature: Double?
    let stream: Bool
    let thinkingEnabled: Bool?
    let tools: [OpenAITool]?
    let toolChoice: String?

    enum CodingKeys: String, CodingKey {
        case model, messages, stream, temperature, tools
        case maxTokens = "max_tokens"
        case thinkingEnabled = "include_reasoning"
        case toolChoice = "tool_choice"
    }

    init(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions,
        visionDisabledModels: Set<String>,
        stream: Bool = true
    ) {
        self.model = model
        self.messages = messages.map { message in
            OpenAIMessage(message: message, modelID: model, visionDisabledModels: visionDisabledModels)
        }
        maxTokens = options.maxTokens
        temperature = options.temperature
        self.stream = stream
        thinkingEnabled = options.thinkingEnabled ? true : nil
        if !tools.isEmpty {
            self.tools = tools.map(OpenAITool.init)
            toolChoice = options.toolChoice?.rawValue ?? "auto"
        } else {
            self.tools = nil
            toolChoice = nil
        }
    }
}

struct OpenAIMessage: Encodable {
    let role: String
    let content: OpenAIContent
    let toolCalls: [OpenAIToolCallRef]?
    let toolCallID: String?

    enum CodingKeys: String, CodingKey {
        case role, content
        case toolCalls = "tool_calls"
        case toolCallID = "tool_call_id"
    }

    init(message: Message, modelID: String = "", visionDisabledModels: Set<String> = []) {
        role = message.role.rawValue
        toolCallID = message.toolCallID

        let toolCallBlocks = message.content.compactMap { block -> ToolCallBlock? in
            if case let .toolCall(tc) = block { return tc }
            return nil
        }

        let textParts = message.content.compactMap { block -> String? in
            if case let .text(t) = block { return t.text }
            return nil
        }
        let hasImage = message.content.contains(where: {
            if case .image = $0 { return true }
            return false
        })
        let visionDisabled = !modelID.isEmpty && visionDisabledModels.contains(modelID)
        let imageParts: [OpenAIContentPart]
        if hasImage, visionDisabled {
            imageParts = []
        } else {
            imageParts = message.content.compactMap { block -> OpenAIContentPart? in
                if case let .image(img) = block {
                    return .imageUrl(url: "data:\(img.mimeType);base64,\(img.data)")
                }
                return nil
            }
        }

        if imageParts.isEmpty, textParts.isEmpty, !toolCallBlocks.isEmpty {
            content = .null
        } else if imageParts.isEmpty {
            var text = textParts.joined(separator: "\n\n")
            if hasImage, visionDisabled {
                if !text.isEmpty {
                    text += "\n\n[Image attachment omitted: this model does not support image input]"
                } else {
                    text = "[Image attachment omitted: this model does not support image input]"
                }
            }
            content = .text(text)
        } else {
            var parts: [OpenAIContentPart] = []
            if !textParts.isEmpty {
                parts.append(.text(textParts.joined(separator: "\n\n")))
            }
            parts.append(contentsOf: imageParts)
            content = .parts(parts)
        }

        if !toolCallBlocks.isEmpty {
            toolCalls = toolCallBlocks.map { tc in
                OpenAIToolCallRef(
                    id: tc.id,
                    name: tc.name,
                    arguments: encodeArguments(tc.arguments)
                )
            }
        } else {
            toolCalls = nil
        }
    }
}

private func encodeArguments(_ args: [String: JSONValue]) -> String {
    let dict = args.compactMapValues { value -> JSONValue? in
        value
    }
    guard let data = try? JSONEncoder().encode(dict) else { return "{}" }
    return String(data: data, encoding: .utf8) ?? "{}"
}

enum OpenAIContent: Encodable {
    case null
    case text(String)
    case parts([OpenAIContentPart])

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .text(t):
            try container.encode(t)
        case let .parts(p):
            try container.encode(p)
        }
    }
}

enum OpenAIContentPart: Encodable {
    case text(String)
    case imageUrl(url: String)

    enum CodingKeys: String, CodingKey {
        case type, text, imageUrl = "image_url"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .text(t):
            try container.encode("text", forKey: .type)
            try container.encode(t, forKey: .text)
        case let .imageUrl(url):
            try container.encode("image_url", forKey: .type)
            try container.encode(["url": url, "detail": "auto"], forKey: .imageUrl)
        }
    }
}

struct OpenAIToolCallRef: Encodable {
    let id: String
    let type = "function"
    let function: OpenAIFunctionRef

    struct OpenAIFunctionRef: Encodable {
        let name: String
        let arguments: String
    }

    init(id: String, name: String, arguments: String) {
        self.id = id
        function = OpenAIFunctionRef(name: name, arguments: arguments)
    }
}

private struct OpenAITool: Encodable {
    let type = "function"
    let function: OpenAIFunction

    struct OpenAIFunction: Encodable {
        let name: String
        let description: String
        let parameters: [String: JSONValue]
    }

    init(_ def: ToolDefinition) {
        function = OpenAIFunction(
            name: def.name,
            description: def.description,
            parameters: def.normalizedInputSchema
        )
    }
}

// MARK: - Streaming Response Types

private struct CompletionChunk: Decodable {
    let choices: [ChunkChoice]?
    let usage: RawUsage?
}

private struct ChunkChoice: Decodable {
    let delta: ChunkDelta
    let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case delta
        case finishReason = "finish_reason"
    }
}

private struct ChunkDelta: Decodable {
    let content: String?
    let reasoning: String?
    let toolCalls: [ToolCallDelta]?

    enum CodingKeys: String, CodingKey {
        case content
        case reasoning = "reasoning_content"
        case toolCalls = "tool_calls"
    }
}

private struct ToolCallDelta: Decodable {
    let id: String?
    let function: ToolCallFunctionDelta?
}

private struct ToolCallFunctionDelta: Decodable {
    let name: String?
    let arguments: String?
}

// MARK: - Non-Streaming Response Types

private struct NonStreamingCompletionResponse: Decodable {
    let choices: [NonStreamingChoice]?
}

private struct NonStreamingChoice: Decodable {
    let message: NonStreamingMessage
}

private struct NonStreamingMessage: Decodable {
    let toolCalls: [NonStreamingToolCall]?

    enum CodingKeys: String, CodingKey {
        case toolCalls = "tool_calls"
    }
}

private struct NonStreamingToolCall: Decodable {
    let id: String
    let function: NonStreamingFunction
}

private struct NonStreamingFunction: Decodable {
    let name: String
    let arguments: String
}

// MARK: - Shared Response Types

private struct RawUsage: Decodable {
    let promptTokens: Int
    let completionTokens: Int?
    let totalTokens: Int

    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
    }
}

private struct StreamErrorResponse: Decodable {
    let error: StreamError
}

private struct StreamError: Decodable {
    let message: String
    let type: String?
}
