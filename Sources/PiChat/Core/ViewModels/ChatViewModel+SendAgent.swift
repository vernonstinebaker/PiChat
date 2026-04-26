import Foundation

public extension ChatViewModel {
    func sendWithImages(provider: any LLMProvider, images: [ImageAttachment]) {
        guard
            !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty,
            !isStreaming else { return }

        let userMessage = ChatMessage(
            role: "user",
            content: inputText,
            images: images.isEmpty ? nil : images
        )
        messages.append(userMessage)
        lastInputText = inputText
        inputText = ""
        isStreaming = true
        streamingContent = ""
        streamingToolCalls = []
        streamingToolResults = [:]
        isUsingTools = false
        tokenPrompt = 0
        tokenCompletion = 0
        lastError = nil
        streamState.reset()

        var requestMessages: [ChatMessage] = []
        let effectivePrompt = ProjectContext.buildSystemPrompt(
            base: systemPrompt,
            projectPath: projectPath
        )
        if !effectivePrompt.isEmpty {
            requestMessages.append(ChatMessage(role: "system", content: effectivePrompt))
        }
        requestMessages.append(contentsOf: messages)

        let request = ChatCompletionRequest(
            model: selectedModel,
            messages: requestMessages,
            maxTokens: maxTokens,
            temperature: temperature,
            stream: true,
            includeReasoning: includeReasoning
        )

        let streamID = UUID()
        activeStreamID = streamID

        streamingTask = Task { @MainActor [weak self, streamID] in
            guard let self else { return }
            var accumulated = ""
            var errorChunkReceived = false
            do {
                for try await chunk in provider.stream(request) {
                    if Task.isCancelled || !isActiveStream(streamID) { break }
                    if let reasoning = chunk.deltaReasoning, !reasoning.isEmpty {
                        streamState.isUsingStructuredReasoning = true
                        streamState.reasoning += reasoning
                        streamingContent = streamState.reasoning
                    }
                    if let content = chunk.deltaContent, !content.isEmpty {
                        accumulated += content
                        streamState.rawMergedContent += content
                        if streamState.isUsingStructuredReasoning {
                            streamState.content += content
                            streamingContent = streamState.content
                        } else {
                            streamingContent = accumulated
                        }
                    }
                    if let usage = chunk.usage {
                        tokenPrompt = usage.promptTokens
                        tokenCompletion = usage.completionTokens
                    }
                    if let errorMessage = chunk.errorMessage {
                        guard isActiveStream(streamID) else { break }
                        messages.append(ChatMessage(role: "assistant", content: "Error: \(errorMessage)"))
                        lastError = errorMessage
                        errorChunkReceived = true
                        break
                    }
                }
                guard isActiveStream(streamID) else { return }
                if !errorChunkReceived {
                    if streamState.isUsingStructuredReasoning {
                        messages.append(ChatMessage(
                            role: "assistant",
                            content: streamState.content.isEmpty ? accumulated : streamState.content,
                            reasoningContent: streamState.reasoning.isEmpty ? nil : streamState.reasoning
                        ))
                    } else if !accumulated.isEmpty {
                        messages.append(ChatMessage(role: "assistant", content: accumulated))
                    }
                }
            } catch {
                guard isActiveStream(streamID) else { return }
                if !(error is CancellationError) {
                    messages.append(ChatMessage(role: "assistant", content: "Error: \(error.localizedDescription)"))
                    lastError = error.localizedDescription
                }
            }
            guard isActiveStream(streamID) else { return }
            streamingContent = ""
            isStreaming = false
            streamingTask = nil
            streamState.reset()
        }
    }

    func sendAgent(provider: any LLMProvider, tools: ToolRegistry) {
        guard
            !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !isStreaming else { return }

        let userMessage = ChatMessage(role: "user", content: inputText)
        messages.append(userMessage)
        inputText = ""
        isStreaming = true
        streamingContent = ""
        streamingToolCalls = []
        streamingToolResults = [:]
        isUsingTools = true
        tokenPrompt = 0
        tokenCompletion = 0
        lastError = nil
        streamState.reset()

        let agentService = AgentService(provider: provider, toolRegistry: tools)

        var requestMessages: [ChatMessage] = []
        if !systemPrompt.isEmpty {
            requestMessages.append(ChatMessage(role: "system", content: systemPrompt))
        }
        requestMessages.append(contentsOf: messages)

        let request = ChatCompletionRequest(
            model: selectedModel,
            messages: requestMessages,
            maxTokens: maxTokens,
            temperature: temperature,
            stream: true,
            includeReasoning: includeReasoning
        )

        let streamID = UUID()
        activeStreamID = streamID

        streamingTask = Task { @MainActor [weak self, streamID] in
            guard let self else { return }
            var accumulated = ""
            var errorChunkReceived = false
            var pendingToolCalls: [ToolCall] = []

            do {
                eventLoop: for try await chunk in agentService.stream(request) {
                    if Task.isCancelled || !isActiveStream(streamID) { break }

                    if let toolCalls = chunk.toolCalls, !toolCalls.isEmpty {
                        pendingToolCalls = toolCalls
                        streamingToolCalls = pendingToolCalls
                    }
                    if let reasoning = chunk.deltaReasoning, !reasoning.isEmpty {
                        streamState.isUsingStructuredReasoning = true
                        streamState.reasoning += reasoning
                        streamingContent = streamState.reasoning
                    }
                    if let content = chunk.deltaContent, !content.isEmpty {
                        if isToolStatusText(content) {
                            streamingContent = content
                        } else {
                            accumulated += content
                            streamState.rawMergedContent += content
                            if streamState.isUsingStructuredReasoning {
                                streamState.content += content
                                streamingContent = streamState.content
                            } else {
                                streamingContent = accumulated
                            }
                        }
                    }
                    if let usage = chunk.usage {
                        tokenPrompt = usage.promptTokens
                        tokenCompletion = usage.completionTokens
                    }
                    if let errorMessage = chunk.errorMessage {
                        guard isActiveStream(streamID) else { break }
                        streamingContent = ""
                        streamState.reset()
                        messages.append(ChatMessage(role: "assistant", content: "Error: \(errorMessage)"))
                        lastError = errorMessage
                        errorChunkReceived = true
                        break eventLoop
                    }
                }
                guard isActiveStream(streamID) else { return }
                if !errorChunkReceived {
                    streamingContent = accumulated
                    if streamState.isUsingStructuredReasoning {
                        messages.append(ChatMessage(
                            role: "assistant",
                            content: streamState.content.isEmpty ? accumulated : streamState.content,
                            reasoningContent: streamState.reasoning.isEmpty ? nil : streamState.reasoning,
                            toolCalls: pendingToolCalls.isEmpty ? nil : pendingToolCalls
                        ))
                    } else if !accumulated.isEmpty || !pendingToolCalls.isEmpty {
                        messages.append(ChatMessage(
                            role: "assistant",
                            content: accumulated,
                            toolCalls: pendingToolCalls.isEmpty ? nil : pendingToolCalls
                        ))
                    }
                }
            } catch {
                guard isActiveStream(streamID) else { return }
                if !(error is CancellationError) {
                    messages.append(ChatMessage(role: "assistant", content: "Error: \(error.localizedDescription)"))
                    lastError = error.localizedDescription
                }
            }
            guard isActiveStream(streamID) else { return }
            streamingContent = ""
            streamingToolCalls = []
            streamingToolResults = [:]
            isUsingTools = false
            isStreaming = false
            streamingTask = nil
            streamState.reset()
        }
    }

    private func isToolStatusText(_ content: String) -> Bool {
        content.hasPrefix("Calling tool:") || content.hasPrefix("Tool result")
    }
}
