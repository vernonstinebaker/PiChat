import Foundation

public struct AgentService: Sendable {
    public let provider: any LLMProvider
    public let toolRegistry: ToolRegistry
    public let maxIterations: Int

    public init(provider: any LLMProvider, toolRegistry: ToolRegistry, maxIterations: Int = 10) {
        self.provider = provider
        self.toolRegistry = toolRegistry
        self.maxIterations = maxIterations
    }

    public func stream(_ request: ChatCompletionRequest) -> AsyncThrowingStream<ChatStreamChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let tools = toolRegistry.definitions()
                    if tools.isEmpty {
                        for try await chunk in provider.stream(request) {
                            if Task.isCancelled { break }
                            continuation.yield(chunk)
                        }
                        continuation.finish()
                        return
                    }

                    var messages = request.messages
                    var iteration = 0

                    outerLoop: while iteration < maxIterations {
                        if Task.isCancelled { break }
                        iteration += 1

                        var updatedRequest = request
                        updatedRequest.messages = messages
                        updatedRequest.tools = tools

                        var assistantContent = ""
                        var toolCalls: [ToolCall] = []

                        for try await chunk in provider.stream(updatedRequest) {
                            if Task.isCancelled { break outerLoop }

                            if let reasoning = chunk.deltaReasoning {
                                continuation.yield(ChatStreamChunk(deltaReasoning: reasoning))
                            }

                            if let content = chunk.deltaContent {
                                assistantContent += content
                                continuation.yield(ChatStreamChunk(deltaContent: content))
                            }

                            if let usage = chunk.usage {
                                continuation.yield(ChatStreamChunk(usage: usage))
                            }

                            if let errorMessage = chunk.errorMessage {
                                continuation.yield(ChatStreamChunk(errorMessage: errorMessage))
                                continuation.finish()
                                return
                            }

                            if let emittedToolCalls = chunk.toolCalls {
                                toolCalls.append(contentsOf: emittedToolCalls)
                                continuation.yield(ChatStreamChunk(
                                    toolCalls: emittedToolCalls,
                                    finishReason: "tool_calls"
                                ))
                            }
                        }

                        if Task.isCancelled { break }

                        if toolCalls.isEmpty { break }

                        messages.append(ChatMessage(
                            role: "assistant",
                            content: assistantContent,
                            toolCalls: toolCalls
                        ))

                        for toolCall in toolCalls {
                            if Task.isCancelled { break outerLoop }

                            continuation.yield(ChatStreamChunk(
                                deltaContent: "Calling tool: \(toolCall.name)"
                            ))

                            let result: String
                            do {
                                result = try await toolRegistry.execute(toolCall: toolCall)
                            } catch {
                                result = "Tool error: \(error.localizedDescription)"
                            }

                            messages.append(ChatMessage(
                                role: "tool",
                                content: result,
                                toolCallId: toolCall.id,
                                toolName: toolCall.name
                            ))
                        }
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
}
