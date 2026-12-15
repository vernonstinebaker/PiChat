import Foundation

public let DEFAULT_REMOTE_REQUEST_TIMEOUT: TimeInterval = 60
public let DEFAULT_LOCAL_REQUEST_TIMEOUT: TimeInterval = 600

public func isLocalProviderURL(_ url: URL) -> Bool {
    guard let host = url.host?.lowercased() else { return false }
    if ["localhost", "127.0.0.1", "::1", "0.0.0.0"].contains(host) { return true }
    if host.hasSuffix(".local") { return true }
    if ["127.", "10.", "192.168."].contains(where: { host.hasPrefix($0) }) { return true }
    guard host.hasPrefix("172.") else { return false }
    let parts = host.split(separator: ".")
    guard parts.count >= 2, let second = Int(parts[1]) else { return false }
    return (16 ... 31).contains(second)
}

public func resolveProviderRequestTimeout(baseURL: URL) -> TimeInterval {
    isLocalProviderURL(baseURL) ? DEFAULT_LOCAL_REQUEST_TIMEOUT : DEFAULT_REMOTE_REQUEST_TIMEOUT
}

private typealias StreamContinuation = AsyncThrowingStream<StreamEvent, Error>.Continuation
private typealias StreamEmission = ThinkTagStreamNormalizer.Emission
private typealias ToolCallResolution = (reason: FinishReason, calls: [AccumulatedToolCall])

private struct StreamRequest: Sendable {
    let model: String
    let messages: [Message]
    let tools: [ToolDefinition]
    let options: StreamOptions
}

private struct ChunkStreamState {
    var finishReason: FinishReason?
    var usage: RawUsage?
    var servedModel: String?
    var sawContentDelta = false
    var sawReasoningDelta = false
    var sawToolCallDelta = false
}

private struct StreamState {
    var accumulator = ToolCallAccumulator()
    var chunk = ChunkStreamState()
    var normalizer: ThinkTagStreamNormalizer

    init(modelID: String) { normalizer = ThinkTagStreamNormalizer(modelID: modelID) }
}

extension FinishReason {
    init(openAIRawValue raw: String) { self = FinishReason(rawValue: raw) ?? .stop }
}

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
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = resolvedTimeout
            config.timeoutIntervalForResource = resolvedResource
            return config
        }()
        session = URLSession(configuration: config)
    }

    public func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        let request = StreamRequest(model: model, messages: messages, tools: tools, options: options)
        return AsyncThrowingStream { continuation in
            let task = Task { await runStream(request, continuation: continuation) }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }
}

extension OpenAIProvider {
    private func runStream(_ request: StreamRequest, continuation: StreamContinuation) async {
        do {
            let urlRequest = try buildRequest(request)
            let (bytes, _) = try await establishConnection(request: urlRequest)
            var state = StreamState(modelID: request.model)
            let cancelled = try await consumeSSEStream(bytes, state: &state, continuation: continuation)
            if cancelled || Task.isCancelled {
                continuation.finish()
                return
            }
            await finalizeStream(request, state: &state, continuation: continuation)
        } catch { continuation.finish(throwing: error is CancellationError ? nil : error) }
    }

    private func consumeSSEStream(
        _ bytes: URLSession.AsyncBytes,
        state: inout StreamState,
        continuation: StreamContinuation
    ) async throws -> Bool {
        var byteBuffer = Data()
        byteBuffer.reserveCapacity(4096)
        var framer = SSEFramer()
        for try await byte in bytes {
            if Task.isCancelled { return true }
            if byte == UInt8(ascii: "\n") {
                let line = String(bytes: byteBuffer, encoding: .utf8) ?? ""
                byteBuffer.removeAll(keepingCapacity: true)
                if let event = framer.ingest(line: line), handle(event, state: &state, continuation: continuation) {
                    return false
                }
            } else {
                byteBuffer.append(byte)
            }
        }
        if Task.isCancelled { return true }
        if !byteBuffer.isEmpty {
            let line = String(bytes: byteBuffer, encoding: .utf8) ?? ""
            if let event = framer.ingest(line: line) {
                _ = handle(event, state: &state, continuation: continuation)
            }
        }
        if let event = framer.finish(), event.data != "[DONE]" {
            _ = handle(event, state: &state, continuation: continuation)
        }
        return false
    }

    private func handle(_ event: SSEEvent, state: inout StreamState, continuation: StreamContinuation) -> Bool {
        if event.data == "[DONE]" { return true }
        processChunk(data: event.data, state: &state, continuation: continuation)
        return false
    }

    private func processChunk(data: String, state: inout StreamState, continuation: StreamContinuation) {
        guard let raw = data.data(using: .utf8) else { return }
        if let errorResp = try? decoder.decode(StreamErrorResponse.self, from: raw) {
            continuation.yield(.error(ProviderError.apiError(errorResp.error.message)))
            continuation.finish()
            return
        }
        guard let chunk = try? decoder.decode(CompletionChunk.self, from: raw) else { return }
        if let servedModel = chunk.model, !servedModel.isEmpty { state.chunk.servedModel = servedModel }
        guard let choice = chunk.choices?.first else { return }
        applyDelta(choice.delta, state: &state, continuation: continuation)
        if let usage = chunk.usage { state.chunk.usage = usage }
        if let rawFinishReason = choice.finishReason {
            let reason = FinishReason(openAIRawValue: rawFinishReason)
            if state.chunk.finishReason != nil, reason == .stop { return }
            state.chunk.finishReason = reason
        }
    }

    private func applyDelta(_ delta: ChunkDelta, state: inout StreamState, continuation: StreamContinuation) {
        if let reasoning = delta.reasoning {
            if !reasoning.isEmpty { state.chunk.sawReasoningDelta = true }
            continuation.yield(.thinkingDelta(reasoning))
        }
        for emission in state.normalizer.ingest(content: delta.content) {
            emit(emission, state: &state, continuation: continuation)
        }
        if let toolCallDeltas = delta.toolCalls {
            if !toolCallDeltas.isEmpty { state.chunk.sawToolCallDelta = true }
            for tcDelta in toolCallDeltas { state.accumulator.update(from: tcDelta) }
        }
    }

    private func emit(_ emission: StreamEmission, state: inout StreamState, continuation: StreamContinuation) {
        switch emission {
        case let .reasoning(text):
            guard !text.isEmpty else { return }
            state.chunk.sawReasoningDelta = true
            continuation.yield(.thinkingDelta(text))
        case let .content(text):
            guard !text.isEmpty else { return }
            state.chunk.sawContentDelta = true
            continuation.yield(.textDelta(text))
        }
    }

    private func finalizeStream(
        _ request: StreamRequest,
        state: inout StreamState,
        continuation: StreamContinuation
    ) async {
        for emission in state.normalizer.finish() {
            emit(emission, state: &state, continuation: continuation)
        }
        let resolution = await resolveFinalToolCalls(request, state: state)
        if resolution.reason == .toolCalls {
            for call in resolution.calls {
                continuation.yield(.toolCallStart(id: call.id, name: call.name))
                continuation.yield(.toolCallDelta(delta: call.argumentsJSON))
                continuation.yield(.toolCallEnd)
            }
        }
        if let usage = state.chunk.usage {
            continuation.yield(.usage(ChatUsage(
                promptTokens: usage.promptTokens,
                completionTokens: usage.completionTokens ?? 0,
                totalTokens: usage.totalTokens,
                cachedTokens: usage.cachedTokens
            )))
        }
        if let served = state.chunk.servedModel { continuation.yield(.servedModel(served)) }
        continuation.yield(.done(finishReason: resolution.reason))
        continuation.finish()
    }

    private func resolveFinalToolCalls(_ request: StreamRequest, state: StreamState) async -> ToolCallResolution {
        var reason = state.chunk.finishReason ?? .stop
        var calls = state.accumulator.finalize()
        let needsFallback = !request.tools.isEmpty && effectiveFallbackNeeded(state.chunk, streamedCalls: calls)
        let shouldFetch = needsFallback || (reason == .toolCalls && calls.contains(where: \.argumentsJSON.isEmpty))
        guard shouldFetch, let fallback = await fetchNonStreamingToolCalls(request), !fallback.isEmpty else {
            return (reason, calls)
        }
        if needsFallback { reason = .toolCalls }
        calls = fallback
        return (reason, calls)
    }
}

extension OpenAIProvider {
    private func establishConnection(request: URLRequest) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
        var attempt = 0
        while true {
            attempt += 1
            do {
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw ProviderError.noConnection(endpoint: request.url?.absoluteString ?? "server")
                }
                guard (200 ... 299).contains(http.statusCode) else {
                    throw await ProviderError.httpError(
                        statusCode: http.statusCode,
                        message: (try? readBody(bytes)) ?? "",
                        retryAfter: RetryPolicy.parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After"))
                    )
                }
                return (bytes, http)
            } catch {
                guard attempt < retryPolicy.maxAttempts, RetryClassifier.isRetryable(error) else {
                    throw Self.terminalConnectionError(error, url: request.url)
                }
                let retryAfter = (error as? ProviderError).flatMap {
                    if case let .httpError(_, _, after) = $0 { after } else { nil }
                }
                try await Task.sleep(for: .seconds(retryPolicy.delay(forAttempt: attempt, retryAfter: retryAfter)))
            }
        }
    }

    private func readBody(_ bytes: URLSession.AsyncBytes) async throws -> String {
        var body = ""
        for try await line in bytes.lines { body += line }
        return body
    }

    private static func terminalConnectionError(_ error: Error, url: URL?) -> Error {
        guard let url, let urlError = error as? URLError else { return error }
        switch urlError.code {
        case .cannotConnectToHost, .timedOut, .networkConnectionLost, .cannotFindHost,
             .dnsLookupFailed, .notConnectedToInternet:
            return ProviderError.noConnection(endpoint: url.absoluteString)
        default:
            return error
        }
    }

    private func buildRequest(_ request: StreamRequest, isStreaming: Bool = true) throws -> URLRequest {
        let url = baseURL.appendingPathComponent("chat/completions")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = timeoutInterval
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue(isStreaming ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        if isStreaming { urlRequest.setValue("no-cache", forHTTPHeaderField: "Cache-Control") }
        if let token = authToken, !token.isEmpty {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (key, value) in headers { urlRequest.setValue(value, forHTTPHeaderField: key) }
        let body = OpenAIRequestBody(
            model: request.model,
            messages: request.messages,
            tools: request.tools,
            options: request.options,
            visionDisabledModels: request.options.visionDisabledModels,
            stream: isStreaming
        )
        urlRequest.httpBody = try JSONEncoder().encode(body)
        return urlRequest
    }

    private func fetchNonStreamingToolCalls(_ request: StreamRequest) async -> [AccumulatedToolCall]? {
        guard let urlRequest = try? buildRequest(request, isStreaming: false) else { return nil }
        let fallbackSession = URLSession(configuration: session.configuration)
        defer { fallbackSession.finishTasksAndInvalidate() }
        guard
            let (data, response) = try? await fallbackSession.data(for: urlRequest),
            let http = response as? HTTPURLResponse,
            (200 ... 299).contains(http.statusCode),
            let completion = try? JSONDecoder().decode(NonStreamingCompletionResponse.self, from: data),
            let toolCalls = completion.choices?.first?.message.toolCalls,
            !toolCalls.isEmpty else { return nil }
        return toolCalls.map {
            AccumulatedToolCall(id: $0.id, name: $0.function.name, argumentsJSON: $0.function.arguments)
        }
    }
}

private func effectiveFallbackNeeded(_ state: ChunkStreamState, streamedCalls: [AccumulatedToolCall]) -> Bool {
    if state.finishReason == .toolCalls {
        return streamedCalls.isEmpty || streamedCalls.contains(where: \.argumentsJSON.isEmpty)
    }
    if !state.sawToolCallDelta {
        return state.finishReason == nil && !state.sawReasoningDelta && !state.sawContentDelta
    }
    return state.finishReason == nil || streamedCalls.contains(where: { !$0.argumentsJSON.hasSuffix("}") })
}
