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

                    let toolPrompt = ToolCallParser.buildToolPrompt(tools: tools)
                    var messages = request.messages
                    injectToolPrompt(into: &messages, prompt: toolPrompt)

                    var iteration = 0

                    outerLoop: while iteration < maxIterations {
                        if Task.isCancelled { break }
                        iteration += 1

                        var updatedRequest = request
                        updatedRequest.messages = messages
                        updatedRequest.tools = tools
                        updatedRequest.toolChoice = toolChoice

                        var assistantContent = ""
                        var nativeToolCalls: [ToolCall] = []

                        for try await chunk in provider.stream(updatedRequest) {
                            if Task.isCancelled { break outerLoop }

                            if let reasoning = chunk.deltaReasoning {
                                continuation.yield(ChatStreamChunk(deltaReasoning: reasoning))
                            }

                            if let content = chunk.deltaContent {
                                assistantContent += content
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
                                nativeToolCalls.append(contentsOf: emittedToolCalls)
                                continuation.yield(ChatStreamChunk(
                                    toolCalls: emittedToolCalls,
                                    finishReason: "tool_calls"
                                ))
                            }
                        }

                        if Task.isCancelled { break }

                        var toolCalls: [ToolCall] = if !nativeToolCalls.isEmpty {
                            nativeToolCalls
                        } else {
                            ToolCallParser.extract(from: assistantContent)
                        }

                        if toolCalls.isEmpty {
                            continuation.yield(ChatStreamChunk(deltaContent: assistantContent))
                            break
                        }

                        let displayContent = ToolCallParser.stripToolCalls(from: assistantContent)
                        if !displayContent.isEmpty {
                            continuation.yield(ChatStreamChunk(deltaContent: displayContent))
                        }

                        messages.append(ChatMessage(
                            role: "assistant",
                            content: assistantContent,
                            toolCalls: toolCalls
                        ))

                        for call in toolCalls {
                            if Task.isCancelled { break outerLoop }

                            continuation.yield(ChatStreamChunk(
                                deltaContent: "Calling tool: \(call.name)"
                            ))

                            let result: String
                            do {
                                result = try await toolRegistry.execute(toolCall: call)
                            } catch {
                                result = "Tool error: \(error.localizedDescription)"
                            }

                            messages.append(ChatMessage(
                                role: "user",
                                content: toolResultPrompt(result),
                                toolCallId: call.id,
                                toolName: call.name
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

    private func injectToolPrompt(into messages: inout [ChatMessage], prompt: String) {
        guard !prompt.isEmpty else { return }
        if let idx = messages.firstIndex(where: { $0.role == "system" }) {
            messages[idx].content += prompt
        } else {
            messages.insert(ChatMessage(role: "system", content: prompt), at: 0)
        }
    }

    private var toolChoice: String {
        "auto"
    }

    private func toolResultPrompt(_ result: String) -> String {
        "<tool_result>\n\(result)\n</tool_result>"
    }
}
