import Foundation

@MainActor
@Observable
public final class ChatViewModel {
    public var selectedModel: String = ""
    public var selectedProviderID: String = ""
    public var systemPrompt: String = "You are a helpful assistant."
    public var temperature: Double = 0.7
    public var maxTokens: Int = 8192
    public var messages: [ChatMessage] = []
    public var inputText: String = ""
    public var isStreaming: Bool = false
    public var streamingContent: String = ""
    public var tokenPrompt: Int = 0
    public var tokenCompletion: Int = 0
    public var lastError: String?
    public var streamState = AssistantStreamState()
    public var streamingToolCalls: [ToolCall] = []
    public var streamingToolResults: [String: String] = [:]
    public var isUsingTools: Bool = false

    public var compatibilityThinking: String {
        let content = streamingContent
        guard !streamState.isUsingStructuredReasoning else { return "" }
        if let start = content.range(of: "<think>"), let end = content.range(of: "</think>") {
            let raw = String(content[start.upperBound ..< end.lowerBound])
            return ToolCallParser.stripToolCalls(from: raw)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let start = content.range(of: "<think>") {
            let raw = String(content[start.upperBound...])
            return ToolCallParser.stripToolCalls(from: raw)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let end = content.range(of: "</think>") {
            let raw = String(content[..<end.lowerBound])
            return ToolCallParser.stripToolCalls(from: raw)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    public var compatibilityResponse: String {
        let content = streamingContent
        guard !streamState.isUsingStructuredReasoning else { return content }
        let thinking = compatibilityThinking
        guard !thinking.isEmpty else { return ToolCallParser.stripToolCalls(from: content) }
        if let end = content.range(of: "</think>") {
            let raw = String(content[end.upperBound...])
            return ToolCallParser.stripToolCalls(from: raw)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    public var hasCompatibilityThinking: Bool {
        !compatibilityThinking.isEmpty
    }

    public var projectPath: String?
    public var lastInputText: String = ""

    public var estimatedTokens: Int {
        var total = 0
        for message in messages {
            total += message.content.count / 4
            if let reasoning = message.reasoningContent {
                total += reasoning.count / 4
            }
        }
        total += systemPrompt.count / 4
        return total
    }

    public var tokensRemaining: Int {
        maxTokens - estimatedTokens
    }

    public var needsCompaction: Bool {
        estimatedTokens > maxTokens * 7 / 10
    }

    var streamingTask: Task<Void, Never>?
    var activeStreamID = UUID()

    public init() {}

    private func invalidateActiveStream() {
        activeStreamID = UUID()
    }

    func isActiveStream(_ streamID: UUID) -> Bool {
        activeStreamID == streamID
    }

    func buildSystemMessages(includeExtra: Bool = true) -> [ChatMessage] {
        let format = ModelFormatConfig.detect(for: selectedModel)
        var prompt = ProjectContext.buildSystemPrompt(
            base: systemPrompt,
            projectPath: projectPath
        )
        if includeExtra, !format.supportsReasoningContent {
            prompt += "\n<think>brief reasoning</think>\nyour final answer"
        }
        guard !prompt.isEmpty else { return [] }
        return [ChatMessage(role: "system", content: prompt)]
    }

    func buildRequest(messages: [ChatMessage]) -> ChatCompletionRequest {
        let format = ModelFormatConfig.detect(for: selectedModel)
        return ChatCompletionRequest(
            model: selectedModel,
            messages: messages,
            maxTokens: maxTokens,
            temperature: temperature,
            stream: true,
            thinkingEnabled: format.requiresReasoningContent
        )
    }

    public func stop() {
        invalidateActiveStream()
        streamingTask?.cancel()
        streamingTask = nil
        isStreaming = false
        streamingToolCalls = []
        streamingToolResults = [:]
        isUsingTools = false

        if streamState.isUsingStructuredReasoning {
            finalizeStructuredMessage()
        } else if !streamState.rawMergedContent.isEmpty {
            finalizeCompatibilityMessage()
        } else if !streamingContent.isEmpty {
            let content = streamingContent
            streamingContent = ""
            messages.append(ChatMessage(role: "assistant", content: content))
        }
        streamingContent = ""
        streamState.reset()
    }

    public func send(provider: any LLMProvider) {
        guard
            !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !isStreaming else { return }

        let userMessage = ChatMessage(role: "user", content: inputText)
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

        var requestMessages = buildSystemMessages()
        requestMessages.append(contentsOf: messages)

        let request = buildRequest(messages: requestMessages)

        let streamID = UUID()
        activeStreamID = streamID

        streamingTask = Task { @MainActor [weak self, streamID] in
            guard let self else { return }

            var accumulated = ""
            var errorChunkReceived = false
            var pendingToolCalls: [ToolCall] = []

            do {
                eventLoop: for try await chunk in provider.stream(request) {
                    if Task.isCancelled || !isActiveStream(streamID) { break }

                    if let toolCalls = chunk.toolCalls, !toolCalls.isEmpty {
                        pendingToolCalls.append(contentsOf: toolCalls)
                        streamingToolCalls = pendingToolCalls
                        isUsingTools = true
                    }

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
                    if !pendingToolCalls.isEmpty {
                        streamingToolCalls = pendingToolCalls
                        messages.append(ChatMessage(
                            role: "assistant",
                            content: accumulated,
                            toolCalls: pendingToolCalls
                        ))
                    } else if streamState.isUsingStructuredReasoning {
                        finalizeStructuredMessage()
                    } else {
                        streamingContent = accumulated
                        if !streamState.rawMergedContent.isEmpty {
                            finalizeCompatibilityMessage()
                        } else if !Task.isCancelled {
                            messages.append(ChatMessage(
                                role: "assistant",
                                content: "No response received from server."
                            ))
                            lastError = "Empty stream"
                        }
                    }
                }
            } catch {
                guard isActiveStream(streamID) else { return }
                if !(error is CancellationError) {
                    messages.append(ChatMessage(
                        role: "assistant",
                        content: "Error: \(error.localizedDescription)"
                    ))
                    lastError = error.localizedDescription
                }
            }

            guard isActiveStream(streamID) else { return }
            streamingContent = ""
            streamingToolCalls = []
            isUsingTools = false
            isStreaming = false
            streamingTask = nil
            streamState.reset()
        }
    }

    private func finalizeStructuredMessage() {
        if !streamState.content.isEmpty {
            messages.append(ChatMessage(
                role: "assistant",
                content: streamState.content,
                reasoningContent: streamState.reasoning.isEmpty ? nil : streamState.reasoning
            ))
        } else if !streamState.rawMergedContent.isEmpty, streamState.hasReasoning {
            let responseText = streamState.rawMergedContent.trimmingCharacters(in: .whitespacesAndNewlines)
            let reasoningText = streamState.reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
            messages.append(ChatMessage(
                role: "assistant",
                content: responseText,
                reasoningContent: reasoningText.isEmpty ? nil : reasoningText
            ))
        } else if streamState.hasReasoning {
            let extracted = ThinkingContentExtractor.extract(from: streamState.reasoning)
            let thinkingToStore = extracted.hasThinking ? extracted.thinking : streamState.reasoning
            let contentToStore = extracted.hasThinking ? extracted.mainContent : ""
            messages.append(ChatMessage(
                role: "assistant",
                content: contentToStore,
                reasoningContent: thinkingToStore.isEmpty ? nil : thinkingToStore
            ))
        } else if !Task.isCancelled {
            messages.append(ChatMessage(
                role: "assistant",
                content: "No response received from server."
            ))
            lastError = "Empty stream"
        }
    }

    private func finalizeCompatibilityMessage() {
        let extracted = ThinkingContentExtractor.extract(from: streamState.rawMergedContent)
        let message = ChatMessage(
            role: "assistant",
            content: extracted.hasThinking ? extracted.mainContent : streamState.rawMergedContent,
            reasoningContent: extracted.hasThinking ? extracted.thinking : nil
        )
        if !message.content.isEmpty || message.reasoningContent != nil {
            messages.append(message)
        } else if !Task.isCancelled {
            messages.append(ChatMessage(
                role: "assistant",
                content: "No response received from server."
            ))
            lastError = "Empty stream"
        }
    }

    public func compact() {
        guard messages.count > 4 else { return }

        let keepCount = max(2, messages.count / 3)
        let firstMessages = Array(messages.prefix(keepCount))

        var summary = "Previous conversation summary:\n"
        for msg in firstMessages {
            let roleName = msg.role == "user" ? "User" : "Assistant"
            let preview = String(msg.content.prefix(200))
            summary += "- \(roleName): \(preview)\n"
        }

        messages = messages.suffix(messages.count - keepCount)
        let compactMessage = ChatMessage(
            role: "system",
            content: summary.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        messages.insert(compactMessage, at: 0)
    }

    public func retry() {
        guard !lastInputText.isEmpty else { return }
        if let last = messages.last, last.role == "assistant", last.content.hasPrefix("Error:") {
            messages.removeLast()
            lastError = nil
        }
        inputText = lastInputText
    }

    public func clearConversation() {
        invalidateActiveStream()
        streamingTask?.cancel()
        streamingTask = nil
        messages.removeAll()
        inputText = ""
        streamingContent = ""
        streamingToolCalls = []
        streamingToolResults = [:]
        isUsingTools = false
        tokenPrompt = 0
        tokenCompletion = 0
        lastError = nil
        isStreaming = false
        streamState.reset()
    }
}
