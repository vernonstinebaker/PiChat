import Foundation

// MARK: - Provider-aware timeout resolution

/// Default request timeout for remote (cloud) providers, in seconds.
public let DEFAULT_REMOTE_REQUEST_TIMEOUT: TimeInterval = 60
/// Default request timeout for local providers (Ollama, LM Studio, etc.), in seconds.
public let DEFAULT_LOCAL_REQUEST_TIMEOUT: TimeInterval = 600

/// Returns `true` when the URL targets a local/loopback inference server.
public func isLocalProviderURL(_ url: URL) -> Bool {
    guard let host = url.host?.lowercased() else { return false }
    if
        host == "localhost"
        || host == "127.0.0.1"
        || host.hasPrefix("127.")
        || host == "::1"
        || host == "0.0.0.0"
        || host.hasSuffix(".local")
    {
        return true
    }
    if host.hasPrefix("10.") || host.hasPrefix("192.168.") {
        return true
    }
    if host.hasPrefix("172.") {
        let parts = host.split(separator: ".")
        if parts.count >= 2, let second = Int(parts[1]), (16 ... 31).contains(second) {
            return true
        }
    }
    return false
}

/// Resolve the appropriate request timeout for a provider base URL.
public func resolveProviderRequestTimeout(baseURL: URL) -> TimeInterval {
    isLocalProviderURL(baseURL) ? DEFAULT_LOCAL_REQUEST_TIMEOUT : DEFAULT_REMOTE_REQUEST_TIMEOUT
}

// MARK: - OpenAI Provider

public final class OpenAIProvider: Provider {
    public let name: String
    public let modelID: String
    public let baseURL: URL
    public let authToken: String?
    public let headers: [String: String]

    private let session: URLSession
    let timeoutInterval: TimeInterval
    let resourceTimeout: TimeInterval
    private let retryPolicy: RetryPolicy
    private let decoder = JSONDecoder()

    private struct ChunkStreamState {
        var finishReason: String?
        var usage: RawUsage?
        var servedModel: String?
        var sawContentDelta = false
        var sawReasoningDelta = false
        var sawToolCallDelta = false
    }

    public init(
        name: String = "openai",
        modelID: String,
        baseURL: URL,
        authToken: String? = nil,
        headers: [String: String] = [:],
        timeoutIntervalForRequest: TimeInterval? = nil,
        timeoutIntervalForResource: TimeInterval? = nil,
        sessionConfiguration: URLSessionConfiguration? = nil,
        retryPolicy: RetryPolicy = .standard
    ) {
        self.name = name
        self.modelID = modelID
        self.baseURL = baseURL
        self.authToken = authToken
        self.headers = headers
        self.retryPolicy = retryPolicy
        let resolvedTimeout = timeoutIntervalForRequest ?? resolveProviderRequestTimeout(baseURL: baseURL)
        timeoutInterval = resolvedTimeout
        let resolvedResource = timeoutIntervalForResource
            ?? max(resolvedTimeout, isLocalProviderURL(baseURL) ? DEFAULT_LOCAL_REQUEST_TIMEOUT : resolvedTimeout)
        resourceTimeout = resolvedResource
        let config = sessionConfiguration ?? {
            let c = URLSessionConfiguration.default
            c.timeoutIntervalForRequest = resolvedTimeout
            c.timeoutIntervalForResource = resolvedResource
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
                    let (bytes, _) = try await establishConnection(request: request)

                    var toolAccumulator = ToolCallAccumulator()
                    var streamState = ChunkStreamState()
                    var resolvedToolCalls: [AccumulatedToolCall]?
                    var normalizer = ThinkTagStreamNormalizer(modelID: model)
                    var byteBuffer = Data()
                    byteBuffer.reserveCapacity(4096)
                    var framer = SSEFramer()
                    var cancelled = false

                    func handleSSEEvent(_ event: SSEEvent) -> Bool {
                        if event.data == "[DONE]" {
                            return true
                        }
                        processChunk(
                            data: event.data,
                            accumulator: &toolAccumulator,
                            streamState: &streamState,
                            normalizer: &normalizer,
                            continuation: continuation
                        )
                        return false
                    }

                    outerLoop: for try await byte in bytes {
                        if Task.isCancelled {
                            cancelled = true
                            break
                        }

                        if byte == UInt8(ascii: "\n") {
                            let line = String(data: byteBuffer, encoding: .utf8) ?? ""
                            byteBuffer.removeAll(keepingCapacity: true)
                            if let event = framer.ingest(line: line), handleSSEEvent(event) {
                                break outerLoop
                            }
                        } else {
                            byteBuffer.append(byte)
                        }
                    }

                    if cancelled || Task.isCancelled {
                        continuation.finish()
                        return
                    }

                    if !byteBuffer.isEmpty {
                        let line = String(data: byteBuffer, encoding: .utf8) ?? ""
                        if let event = framer.ingest(line: line), handleSSEEvent(event) {
                            // [DONE] in trailing line
                        }
                    }
                    if let event = framer.finish(), event.data != "[DONE]" {
                        _ = handleSSEEvent(event)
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
                            totalTokens: usage.totalTokens,
                            cachedTokens: usage.cachedTokens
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
                    if let served = streamState.servedModel {
                        continuation.yield(.servedModel(served))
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

    /// Establish a streaming connection with transient-failure retry:
    /// retryable HTTP statuses (429/5xx), `Retry-After` hints, and connection
    /// errors (lost/timeout/refused) are retried with exponential backoff.
    /// Only connection establishment is retried — once bytes start flowing,
    /// partial responses are surfaced to the caller for agent-level resume.
    private func establishConnection(request: URLRequest) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
        var attempt = 0
        while true {
            attempt += 1
            do {
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw ProviderError.noConnection(
                        endpoint: request.url?.absoluteString ?? "server"
                    )
                }
                guard (200 ... 299).contains(http.statusCode) else {
                    throw await ProviderError.httpError(
                        statusCode: http.statusCode,
                        message: (try? readBody(bytes)) ?? "",
                        retryAfter: RetryPolicy.parseRetryAfter(
                            http.value(forHTTPHeaderField: "Retry-After")
                        )
                    )
                }
                return (bytes, http)
            } catch {
                guard attempt < retryPolicy.maxAttempts, RetryClassifier.isRetryable(error) else {
                    throw Self.terminalConnectionError(error, url: request.url)
                }
                let retryAfter: TimeInterval? = if
                    let providerError = error as? ProviderError,
                    case let .httpError(_, _, after) = providerError
                {
                    after
                } else {
                    nil
                }
                try await Task.sleep(for: .seconds(
                    retryPolicy.delay(forAttempt: attempt, retryAfter: retryAfter)
                ))
            }
        }
    }

    private func readBody(_ bytes: URLSession.AsyncBytes) async throws -> String {
        var body = ""
        for try await line in bytes.lines {
            body += line
        }
        return body
    }

    /// Wraps terminal connection-establishment failures so the endpoint is
    /// always named; non-connection errors pass through untouched.
    private static func terminalConnectionError(_ error: Error, url: URL?) -> Error {
        guard let url else { return error }
        guard let urlError = error as? URLError else { return error }
        switch urlError.code {
        case .cannotConnectToHost, .timedOut, .networkConnectionLost, .cannotFindHost,
             .dnsLookupFailed, .notConnectedToInternet:
            return ProviderError.noConnection(endpoint: url.absoluteString)
        default:
            return error
        }
    }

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

        for (key, value) in headers {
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

        if let errorResp = try? decoder.decode(StreamErrorResponse.self, from: raw) {
            continuation.yield(.error(ProviderError.apiError(errorResp.error.message)))
            continuation.finish()
            return
        }

        guard let chunk = try? decoder.decode(CompletionChunk.self, from: raw) else { return }
        if let servedModel = chunk.model, !servedModel.isEmpty {
            streamState.servedModel = servedModel
        }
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

        if let usage = chunk.usage {
            streamState.usage = usage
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
