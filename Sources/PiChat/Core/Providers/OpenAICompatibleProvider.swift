import Foundation

public final class OpenAICompatibleProvider: LLMProvider, Sendable {
    public let baseURL: URL
    public let authToken: String?

    private let session: URLSession

    public init(
        baseURL: URL,
        authToken: String? = nil,
        timeoutIntervalForRequest: TimeInterval? = nil,
        timeoutIntervalForResource: TimeInterval = 300,
        sessionConfiguration: URLSessionConfiguration? = nil
    ) {
        self.baseURL = baseURL
        self.authToken = authToken

        let resolvedTimeout = timeoutIntervalForRequest ?? resolveProviderRequestTimeout(baseURL: baseURL)
        let config = sessionConfiguration ?? {
            let c = URLSessionConfiguration.default
            c.timeoutIntervalForRequest = resolvedTimeout
            c.timeoutIntervalForResource = timeoutIntervalForResource
            return c
        }()
        session = URLSession(configuration: config)
    }

    public func stream(_ request: ChatCompletionRequest) -> AsyncThrowingStream<ChatStreamChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var streamRequest = request
                    streamRequest.stream = true

                    let urlRequest = try makeRequest(for: streamRequest)
                    let (bytes, response) = try await session.bytes(for: urlRequest)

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

                    var byteBuffer: [UInt8] = []
                    var lineBuffer = ""
                    var sseBuffer = ""
                    var accumulator = ToolCallAccumulator()
                    var normalizer = ThinkTagStreamNormalizer(modelID: request.model)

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
                                        for emission in normalizer.finish() {
                                            Self.yield(emission, continuation: continuation)
                                        }
                                        continuation.finish()
                                        return
                                    }
                                    Self.process(
                                        data: data,
                                        accumulator: &accumulator,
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

                    if !byteBuffer.isEmpty, let line = String(bytes: byteBuffer, encoding: .utf8) {
                        sseBuffer = line
                    }
                    if sseBuffer.hasPrefix("data: ") {
                        let data = String(sseBuffer.dropFirst(6))
                        if data != "[DONE]" {
                            Self.process(
                                data: data,
                                accumulator: &accumulator,
                                normalizer: &normalizer,
                                continuation: continuation
                            )
                        }
                    }
                    for emission in normalizer.finish() {
                        Self.yield(emission, continuation: continuation)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    private func makeRequest(for request: ChatCompletionRequest) throws -> URLRequest {
        let url = baseURL.appendingPathComponent("chat/completions")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        if let token = authToken, !token.isEmpty {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let body = OpenAIRequestBody(from: request)
        do {
            urlRequest.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw ProviderError.encodingError(error)
        }

        return urlRequest
    }

    private static func process(
        data: String,
        accumulator: inout ToolCallAccumulator,
        normalizer: inout ThinkTagStreamNormalizer,
        continuation: AsyncThrowingStream<ChatStreamChunk, Error>.Continuation
    ) {
        guard let raw = data.data(using: .utf8) else { return }

        if let errorResp = try? JSONDecoder().decode(StreamErrorResponse.self, from: raw) {
            continuation.yield(ChatStreamChunk(errorMessage: errorResp.error.message))
            continuation.finish()
            return
        }

        guard let chunk = try? JSONDecoder().decode(CompletionChunk.self, from: raw) else { return }
        let choice = chunk.choices?.first

        if let toolCallDeltas = choice?.delta?.toolCalls {
            for delta in toolCallDeltas {
                accumulator.update(from: delta)
            }
        }

        let finishReason = choice?.finishReason

        if finishReason == "tool_calls" {
            let calls = accumulator.finalize()
            if !calls.isEmpty {
                continuation.yield(ChatStreamChunk(toolCalls: calls, finishReason: "tool_calls"))
            }
            return
        }

        let delta = choice?.delta
        var usage: ChatUsage?
        if let raw = chunk.usage {
            usage = ChatUsage(
                promptTokens: raw.promptTokens,
                completionTokens: raw.completionTokens,
                totalTokens: raw.totalTokens
            )
        }

        let normalizedContent = normalizer.ingest(content: delta?.content)
        let hasContent = !normalizedContent.isEmpty || delta?.reasoning != nil || usage != nil
        let fr = finishReason == "stop" ? "stop" : finishReason
        if hasContent || fr != nil {
            if let reasoning = delta?.reasoning {
                continuation.yield(ChatStreamChunk(deltaReasoning: reasoning))
            }
            for emission in normalizedContent {
                yield(emission, continuation: continuation)
            }
            if usage != nil || fr != nil {
                continuation.yield(ChatStreamChunk(usage: usage, finishReason: fr))
            }
        }
    }

    private static func yield(
        _ emission: ThinkTagStreamNormalizer.Emission,
        continuation: AsyncThrowingStream<ChatStreamChunk, Error>.Continuation
    ) {
        switch emission {
        case let .reasoning(text):
            continuation.yield(ChatStreamChunk(deltaReasoning: text))
        case let .content(text):
            continuation.yield(ChatStreamChunk(deltaContent: text))
        }
    }
}

// MARK: - Private Helpers (shared with MLXProvider pattern)

private struct ToolCallAccumulator {
    private struct Partial {
        var id: String
        var name: String
        var arguments: String
    }

    private var partials: [String: Partial] = [:]
    private var orderedIds: [String] = []

    mutating func update(from delta: ToolCallDelta) {
        let key = delta.id ?? ""
        if var existing = partials[key] {
            existing.arguments += delta.function?.arguments ?? ""
            if let name = delta.function?.name, !name.isEmpty, existing.name.isEmpty {
                existing.name = name
            }
            if let id = delta.id, !id.isEmpty, existing.id.isEmpty {
                existing.id = id
            }
            partials[key] = existing
        } else {
            orderedIds.append(key)
            partials[key] = Partial(
                id: delta.id ?? "",
                name: delta.function?.name ?? "",
                arguments: delta.function?.arguments ?? ""
            )
        }
    }

    func finalize() -> [ToolCall] {
        orderedIds.compactMap { partials[$0] }
            .map { ToolCall(id: $0.id, name: $0.name, argumentsJSON: $0.arguments) }
    }
}

private struct OpenAIRequestBody: Encodable {
    let model: String
    let messages: [ChatMessage]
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

    init(from request: ChatCompletionRequest) {
        model = request.model
        messages = request.messages
        maxTokens = request.maxTokens
        temperature = request.temperature
        stream = true
        thinkingEnabled = request.thinkingEnabled
        if let t = request.tools, !t.isEmpty {
            tools = t.map(OpenAITool.init)
            toolChoice = request.toolChoice ?? "auto"
        } else {
            tools = nil
            toolChoice = nil
        }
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

private struct CompletionChunk: Decodable {
    let choices: [ChunkChoice]?
    let usage: RawUsage?
}

private struct ChunkChoice: Decodable {
    let delta: ChunkDelta?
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

private struct RawUsage: Decodable {
    let promptTokens: Int
    let completionTokens: Int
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
