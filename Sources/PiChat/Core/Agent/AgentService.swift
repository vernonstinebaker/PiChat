import Foundation

public struct AgentService: Sendable {
    public let provider: any LLMProvider
    public let toolRegistry: ToolRegistry
    public let strategy: ToolCallParsingStrategy
    public let maxIterations: Int
    public let maxRetriesOnDescription: Int

    public init(
        provider: any LLMProvider,
        toolRegistry: ToolRegistry,
        strategy: ToolCallParsingStrategy = XMLToolCallStrategy(),
        maxIterations: Int = 10,
        maxRetriesOnDescription: Int = 2
    ) {
        self.provider = provider
        self.toolRegistry = toolRegistry
        self.strategy = strategy
        self.maxIterations = maxIterations
        self.maxRetriesOnDescription = maxRetriesOnDescription
    }

    public func stream(_ request: ChatCompletionRequest) -> AsyncThrowingStream<ChatStreamChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let tools = toolRegistry.definitions()
                    guard !tools.isEmpty else {
                        for try await chunk in provider.stream(request) {
                            if Task.isCancelled { break }
                            continuation.yield(chunk)
                        }
                        continuation.finish()
                        return
                    }

                    let toolPrompt = strategy.buildToolPrompt(tools: tools)
                    var messages = request.messages
                    injectToolPrompt(into: &messages, prompt: toolPrompt)

                    var iteration = 0

                    outerLoop: while iteration < maxIterations {
                        if Task.isCancelled { break }
                        iteration += 1

                        var updatedRequest = request
                        updatedRequest.messages = messages
                        updatedRequest.tools = tools
                        updatedRequest.toolChoice = "auto"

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
                            let calls = strategy.detectNative(from: chunk)
                            if !calls.isEmpty {
                                nativeToolCalls.append(contentsOf: calls)
                                continuation.yield(ChatStreamChunk(
                                    toolCalls: calls,
                                    finishReason: "tool_calls"
                                ))
                            }
                        }

                        if Task.isCancelled { break }

                        let toolCalls: [ToolCall] = if !nativeToolCalls.isEmpty {
                            nativeToolCalls
                        } else {
                            strategy.detectText(from: assistantContent)
                        }

                        if toolCalls.isEmpty {
                            if
                                iteration < maxRetriesOnDescription + 1,
                                ToolCallParser.containsToolDescription(
                                    text: assistantContent, tools: tools
                                )
                            {
                                print(
                                    "[AgentService] Retry \(iteration)/\(maxRetriesOnDescription): model described tools, retrying"
                                )
                                messages.append(ChatMessage(
                                    role: "assistant",
                                    content: assistantContent
                                ))
                                let firstTool = tools.first?.name ?? "tool"
                                messages.append(ChatMessage(
                                    role: "user",
                                    content: """
                                    Output ONLY this tool call and nothing else:
                                    <tool>{"name":"\(firstTool)","arguments":{}}</tool>
                                    """
                                ))
                                continue outerLoop
                            }
                            continuation.yield(ChatStreamChunk(deltaContent: assistantContent))
                            break
                        }

                        let displayContent = strategy.stripMarkup(from: assistantContent)
                        if !displayContent.isEmpty {
                            continuation.yield(ChatStreamChunk(deltaReasoning: displayContent))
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
                                content: "<tool_result>\n\(result)\n</tool_result>",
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
        let fullPrompt = """
        You are PiChat, an AI coding agent. Your role is to use tools to complete tasks.
        Never describe what you will do. Always call the tool directly.

        \(prompt)
        """
        if let idx = messages.firstIndex(where: { $0.role == "system" }) {
            messages[idx].content = fullPrompt + "\n" + messages[idx].content
        } else {
            messages.insert(ChatMessage(role: "system", content: fullPrompt), at: 0)
        }
    }
}
