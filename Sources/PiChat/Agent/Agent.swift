import Foundation

public actor Agent {
    public let provider: any Provider
    public var tools: ToolRegistry
    public var messages: [Message]
    public var config: AgentConfig
    public var queue: MessageQueue

    public init(
        provider: any Provider,
        tools: ToolRegistry,
        config: AgentConfig = AgentConfig()
    ) {
        self.provider = provider
        self.tools = tools
        messages = []
        self.config = config
        queue = MessageQueue()
    }

    public nonisolated func run(
        input: String,
        abort: AbortSignal? = nil
    ) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    try await self._runWithContinuation(
                        input: input,
                        abort: abort,
                        continuation: continuation
                    )
                    if !Task.isCancelled {
                        continuation.finish()
                    }
                } catch {
                    if !Task.isCancelled {
                        continuation.finish(throwing: error)
                    }
                }
            }
        }
    }

    public nonisolated func run(
        messages: [Message],
        abort: AbortSignal? = nil
    ) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    await self._runMessagesWithContinuation(
                        messages: messages,
                        abort: abort,
                        continuation: continuation
                    )
                    if !Task.isCancelled {
                        continuation.finish()
                    }
                } catch {
                    if !Task.isCancelled {
                        continuation.finish(throwing: error)
                    }
                }
            }
        }
    }

    private func _runWithContinuation(
        input: String,
        abort: AbortSignal?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async throws {
        let userMessage = Message(
            role: .user,
            content: [.text(TextContent(text: input))]
        )
        messages.append(userMessage)
        continuation.yield(.agentStart)
        continuation.yield(.messageStart(userMessage))
        continuation.yield(.messageEnd(userMessage))

        try await runLoop(abort: abort, continuation: continuation)
        continuation.yield(.agentEnd)
    }

    private func _runMessagesWithContinuation(
        messages inputMessages: [Message],
        abort: AbortSignal?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async {
        for msg in inputMessages {
            messages.append(msg)
            continuation.yield(.messageStart(msg))
            continuation.yield(.messageEnd(msg))
        }
        continuation.yield(.agentStart)
        do {
            try await runLoop(abort: abort, continuation: continuation)
            continuation.yield(.agentEnd)
        } catch {
            continuation.yield(.error(error.localizedDescription))
        }
    }

    private func runLoop(
        abort: AbortSignal?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async throws {
        var turnIndex = 0

        while turnIndex < config.maxToolIterations {
            if let abort, abort.isAborted { return }
            if Task.isCancelled { return }

            turnIndex += 1
            continuation.yield(.turnStart(index: turnIndex))

            let steeringMessages = queue.popSteering()
            for msg in steeringMessages {
                messages.append(msg)
                continuation.yield(.messageStart(msg))
                continuation.yield(.messageEnd(msg))
            }

            let toolDefs = tools.definitions()
            let stream = provider.stream(
                model: provider.modelID,
                messages: messages,
                tools: toolDefs,
                options: StreamOptions()
            )

            var assistantContent: [MessageContent] = []
            var streamToolCalls: [StreamToolCall] = []
            var streamError: Error?

            for try await event in stream {
                if let abort, abort.isAborted { return }
                if Task.isCancelled { return }

                switch event {
                case .start:
                    break
                case let .textDelta(text):
                    assistantContent.append(.text(TextContent(text: text)))
                case .thinkingDelta:
                    break
                case .thinkingEnd:
                    break
                case let .toolCallStart(_, id, name):
                    streamToolCalls.append(StreamToolCall(id: id, name: name, argumentsJSON: ""))
                case let .toolCallDelta(_, delta):
                    if var last = streamToolCalls.popLast() {
                        last.argumentsJSON += delta
                        streamToolCalls.append(last)
                    }
                case .toolCallEnd:
                    break
                case .usage:
                    break
                case let .done(reason):
                    if reason == .toolCalls {
                        for tc in streamToolCalls {
                            assistantContent.append(.toolCall(ToolCallBlock(
                                id: tc.id,
                                name: tc.name,
                                arguments: parseArgumentsJSON(tc.argumentsJSON)
                            )))
                        }
                    }
                    let assistantMessage = Message(
                        role: .assistant,
                        content: assistantContent
                    )
                    messages.append(assistantMessage)
                    continuation.yield(.messageStart(assistantMessage))
                    continuation.yield(.messageEnd(assistantMessage))
                case let .error(error):
                    streamError = error
                    continuation.yield(.error(error.localizedDescription))
                }
            }

            if let error = streamError {
                throw error
            }

            let allToolCalls = parseToolCalls(streamToolCalls)
            if allToolCalls.isEmpty {
                let followUp = queue.popFollowUp()
                if followUp.isEmpty { return }
                for msg in followUp {
                    messages.append(msg)
                }
                continue
            }

            for call in allToolCalls {
                continuation.yield(.toolExecutionStart(
                    toolCallID: call.id,
                    toolName: call.name
                ))
                do {
                    let result = try await tools.execute(toolCall: call)
                    continuation.yield(.toolExecutionEnd(
                        toolCallID: call.id,
                        toolName: call.name,
                        result: .success(result)
                    ))
                    messages.append(Message(
                        role: .tool,
                        content: [.text(TextContent(text: result))],
                        toolCallID: call.id,
                        toolName: call.name
                    ))
                } catch {
                    continuation.yield(.toolExecutionEnd(
                        toolCallID: call.id,
                        toolName: call.name,
                        result: .failure(error)
                    ))
                    messages.append(Message(
                        role: .tool,
                        content: [.text(TextContent(text: "Error: \(error.localizedDescription)"))],
                        toolCallID: call.id,
                        toolName: call.name
                    ))
                }
            }

            continuation.yield(.turnEnd(index: turnIndex))
        }
    }

    private func parseToolCalls(_ streamCalls: [StreamToolCall]) -> [ToolCall] {
        guard !streamCalls.isEmpty else {
            return parseXMLToolCallsFromMessages()
        }
        return streamCalls.map { tc in
            ToolCall(id: tc.id, name: tc.name, argumentsJSON: tc.argumentsJSON)
        }
    }

    private func parseXMLToolCallsFromMessages() -> [ToolCall] {
        var result: [ToolCall] = []
        for msg in messages where msg.role == .assistant {
            for block in msg.content {
                if case let .text(text) = block {
                    let parsed = ToolCallParser.extract(from: text.text)
                    result.append(contentsOf: parsed)
                }
            }
        }
        return result
    }
}

private struct StreamToolCall {
    var id: String
    var name: String
    var argumentsJSON: String
}

private func parseArgumentsJSON(_ json: String) -> [String: JSONValue] {
    guard
        let data = json.data(using: .utf8),
        let dict = try? JSONDecoder().decode([String: JSONValue].self, from: data) else
    {
        return [:]
    }
    return dict
}
