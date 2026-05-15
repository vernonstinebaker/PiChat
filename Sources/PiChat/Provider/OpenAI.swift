import Foundation

// MARK: - OpenAI Provider

public final class OpenAIProvider: Provider {
    public let name: String
    public let api: String
    public let modelID: String
    public let baseURL: URL
    public let authToken: String?

    private let session: URLSession

    public init(
        name: String = "openai",
        api: String = "openai-completions",
        modelID: String,
        baseURL: URL,
        authToken: String? = nil,
        timeoutIntervalForRequest: TimeInterval = 60,
        timeoutIntervalForResource: TimeInterval = 300
    ) {
        self.name = name
        self.api = api
        self.modelID = modelID
        self.baseURL = baseURL
        self.authToken = authToken
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = timeoutIntervalForRequest
        config.timeoutIntervalForResource = timeoutIntervalForResource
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

                    var byteBuffer: [UInt8] = []
                    var lineBuffer = ""
                    var sseBuffer = ""

                    for try await byte in bytes {
                        if Task.isCancelled { break }

                        if byte == UInt8(ascii: "\n") {
                            if let line = String(bytes: byteBuffer, encoding: .utf8) {
                                lineBuffer = line
                            }
                            byteBuffer = []

                            if lineBuffer.isEmpty {
                                if sseBuffer.hasPrefix("data: ") {
                                    let data = String(sseBuffer.dropFirst(6))
                                    sseBuffer = ""
                                    if data == "[DONE]" {
                                        continuation.finish()
                                        return
                                    }
                                    processChunk(
                                        data: data,
                                        accumulator: &toolAccumulator,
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

                    if !byteBuffer.isEmpty, let line = String(bytes: byteBuffer, encoding: .utf8) {
                        sseBuffer = line
                    }
                    if sseBuffer.hasPrefix("data: ") {
                        let data = String(sseBuffer.dropFirst(6))
                        if data != "[DONE]" {
                            processChunk(
                                data: data,
                                accumulator: &toolAccumulator,
                                continuation: continuation
                            )
                        }
                    }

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

    private func buildRequest(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) throws -> URLRequest {
        let url = baseURL.appendingPathComponent("chat/completions")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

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
            options: options
        )
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    private func processChunk(
        data: String,
        accumulator: inout ToolCallAccumulator,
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
            continuation.yield(.thinkingDelta(reasoning))
        }

        if let content = delta.content {
            continuation.yield(.textDelta(content))
        }

        if let toolCallDeltas = delta.toolCalls {
            for tcDelta in toolCallDeltas {
                accumulator.update(from: tcDelta)
            }
        }

        if let finishReason = choice.finishReason {
            if finishReason == "tool_calls" {
                let calls = accumulator.finalize()
                for call in calls {
                    continuation.yield(.toolCallStart(
                        index: call.index,
                        id: call.id,
                        name: call.name
                    ))
                    continuation.yield(.toolCallDelta(
                        index: call.index,
                        delta: call.argumentsJSON
                    ))
                    continuation.yield(.toolCallEnd(index: call.index))
                }
            }

            if let usage = chunk.usage {
                continuation.yield(.usage(ChatUsage(
                    promptTokens: usage.promptTokens,
                    completionTokens: usage.completionTokens ?? 0,
                    totalTokens: usage.totalTokens
                )))
            }

            let reason: FinishReason = switch finishReason {
            case "stop": .stop
            case "length": .length
            case "tool_calls": .toolCalls
            case "content_filter": .contentFilter
            case "error": .error
            default: .stop
            }
            continuation.yield(.done(finishReason: reason))
        }
    }
}

// MARK: - Tool Call Accumulator

private struct AccumulatedToolCall {
    var index: Int
    var id: String
    var name: String
    var argumentsJSON: String
}

private struct ToolCallAccumulator {
    private var calls: [Int: AccumulatedToolCall] = [:]

    mutating func update(from delta: ToolCallDelta) {
        var call = calls[delta.index] ?? AccumulatedToolCall(
            index: delta.index,
            id: "",
            name: "",
            argumentsJSON: ""
        )

        if let id = delta.id { call.id += id }
        if let name = delta.function?.name { call.name += name }
        if let args = delta.function?.arguments { call.argumentsJSON += args }

        calls[delta.index] = call
    }

    func finalize() -> [AccumulatedToolCall] {
        calls.sorted { $0.key < $1.key }.map(\.value)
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

    init(model: String, messages: [Message], tools: [ToolDefinition], options: StreamOptions) {
        self.model = model
        self.messages = messages.map { message in
            OpenAIMessage(message: message)
        }
        maxTokens = options.maxTokens
        temperature = options.temperature
        stream = true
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

private struct OpenAIMessage: Encodable {
    let role: String
    let content: OpenAIContent
    let toolCalls: [OpenAIToolCallRef]?
    let toolCallID: String?

    enum CodingKeys: String, CodingKey {
        case role, content
        case toolCalls = "tool_calls"
        case toolCallID = "tool_call_id"
    }

    init(message: Message) {
        role = message.role.rawValue
        toolCallID = message.toolCallID

        let textParts = message.content.compactMap { block -> String? in
            if case let .text(t) = block { return t.text }
            return nil
        }
        let imageParts = message.content.compactMap { block -> OpenAIContentPart? in
            if case let .image(img) = block {
                return .imageUrl(url: "data:\(img.mimeType);base64,\(img.data)")
            }
            return nil
        }

        if imageParts.isEmpty {
            content = .text(textParts.joined(separator: "\n\n"))
        } else {
            var parts: [OpenAIContentPart] = []
            if !textParts.isEmpty {
                parts.append(.text(textParts.joined(separator: "\n\n")))
            }
            parts.append(contentsOf: imageParts)
            content = .parts(parts)
        }

        let toolCallBlocks = message.content.compactMap { block -> ToolCallBlock? in
            if case let .toolCall(tc) = block { return tc }
            return nil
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

private enum OpenAIContent: Encodable {
    case text(String)
    case parts([OpenAIContentPart])

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .text(t):
            try container.encode(t)
        case let .parts(p):
            try container.encode(p)
        }
    }
}

private enum OpenAIContentPart: Encodable {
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

private struct OpenAIToolCallRef: Encodable {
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
            parameters: def.inputSchema
        )
    }
}

// MARK: - Response Types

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
    let index: Int
    let id: String?
    let function: ToolCallFunctionDelta?
}

private struct ToolCallFunctionDelta: Decodable {
    let name: String?
    let arguments: String?
}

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
