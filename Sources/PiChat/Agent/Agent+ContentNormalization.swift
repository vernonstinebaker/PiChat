import Foundation

extension Agent {
    func normalizeTextToolCalls(in content: inout [MessageContent]) {
        var normalizedContent: [MessageContent] = []
        var extractedToolCalls: [ToolCallBlock] = []
        var didSanitizeMarkup = false

        for block in content {
            guard case let .text(text) = block else {
                normalizedContent.append(block)
                continue
            }

            let normalized = normalizeTextBlock(text)
            didSanitizeMarkup = didSanitizeMarkup || normalized.didSanitizeMarkup
            extractedToolCalls.append(contentsOf: normalized.toolCalls)
            if let replacement = normalized.text {
                normalizedContent.append(.text(replacement))
            }
        }

        if !extractedToolCalls.isEmpty {
            normalizedContent.removeAll { block in
                if case .toolCall = block {
                    return true
                }
                return false
            }
            normalizedContent.append(contentsOf: extractedToolCalls.map(MessageContent.toolCall))
            content = normalizedContent
        } else if didSanitizeMarkup {
            content = normalizedContent
        }
    }
}

private struct NormalizedTextBlock {
    var text: TextContent?
    var toolCalls: [ToolCallBlock]
    var didSanitizeMarkup: Bool
}

private func normalizeTextBlock(_ text: TextContent) -> NormalizedTextBlock {
    let parsed = ToolCallParser.extract(from: text.text)
    let containsToolMarkup = ToolCallParser.containsToolMarkup(text.text)
    let stripped = ToolCallParser.stripToolCalls(from: text.text)
    let sanitized = containsToolMarkup && ToolCallParser.containsToolMarkup(stripped)
        ? stripOrphanToolMarkup(from: stripped)
        : stripped

    if parsed.isEmpty {
        guard containsToolMarkup else {
            return NormalizedTextBlock(text: text, toolCalls: [], didSanitizeMarkup: false)
        }
        let replacement = sanitized.isEmpty
            ? nil
            : TextContent(text: sanitized, textSignature: text.textSignature)
        return NormalizedTextBlock(text: replacement, toolCalls: [], didSanitizeMarkup: true)
    }

    let toolCalls = parsed.map {
        ToolCallBlock(id: $0.id, name: $0.name, arguments: parseArgumentsJSON($0.argumentsJSON))
    }
    guard !sanitized.isEmpty else {
        return NormalizedTextBlock(text: nil, toolCalls: toolCalls, didSanitizeMarkup: false)
    }
    let replacement = TextContent(text: sanitized, textSignature: text.textSignature)
    return NormalizedTextBlock(
        text: replacement,
        toolCalls: toolCalls,
        didSanitizeMarkup: sanitized != text.text
    )
}

func stripOrphanToolMarkup(from text: String) -> String {
    let markers = [
        "<tool_calls>",
        "</tool_calls>",
        "<tool_call>",
        "</tool_call>",
        "<|function_call|>",
        "<|/function_call|>",
        "<tool>",
        "</tool>",
        "<arg_key>",
        "</arg_key>",
        "<arg_value>",
        "</arg_value>"
    ]

    guard let firstMarker = markers.compactMap({ text.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) else {
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    return String(text[..<firstMarker.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
}

func invertChannels(thinkingText: String, in content: inout [MessageContent]) {
    // Swap channels: accumulated .text blocks become .thinking; thinkingText becomes .text.
    let accumulatedText = content.compactMap { block -> String? in
        if case let .text(t) = block {
            return t.text
        }
        return nil
    }.joined()
    content.removeAll { block in
        if case .text = block {
            return true
        }
        return false
    }
    if !accumulatedText.isEmpty {
        content.insert(.thinking(ThinkingContent(thinking: accumulatedText)), at: 0)
    }
    if !thinkingText.isEmpty {
        content.append(.text(TextContent(text: thinkingText)))
    }
}

func appendTextDelta(_ text: String, to content: inout [MessageContent]) {
    guard !text.isEmpty else { return }
    if
        let lastIndex = content.indices.last,
        case let .text(existing) = content[lastIndex]
    {
        content[lastIndex] = .text(TextContent(text: existing.text + text, textSignature: existing.textSignature))
        return
    }
    content.append(.text(TextContent(text: text)))
}

func appendThinkingDelta(_ thinking: String, to content: inout [MessageContent]) {
    guard !thinking.isEmpty else { return }
    if
        let thinkingIndex = content.firstIndex(where: {
            if case .thinking = $0 {
                return true
            }
            return false
        }),
        case let .thinking(existing) = content[thinkingIndex]
    {
        content[thinkingIndex] = .thinking(ThinkingContent(
            thinking: existing.thinking + thinking,
            signature: existing.signature
        ))
        return
    }
    content.insert(.thinking(ThinkingContent(thinking: thinking)), at: 0)
}

func activityOnlyMessage(from message: Message) -> Message? {
    let activityContent = message.content.compactMap { block -> MessageContent? in
        guard case let .text(text) = block else { return nil }
        let trimmed = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return .text(TextContent(
            text: text.text,
            textSignature: activityStreamOnlyTextSignature
        ))
    }

    guard !activityContent.isEmpty else { return nil }

    return Message(
        id: message.id,
        role: .assistant,
        content: activityContent,
        createdAt: message.createdAt
    )
}

func appendToolCallBlocks(_ calls: [StreamToolCall], to content: inout [MessageContent]) {
    let validCalls = calls.filter(\.hasValidIdentity)
    guard !validCalls.isEmpty else { return }
    content.removeAll { block in
        if case .toolCall = block {
            return true
        }
        return false
    }
    content.append(contentsOf: validCalls.map { tc in
        .toolCall(ToolCallBlock(
            id: tc.id,
            name: tc.name,
            arguments: parseArgumentsJSON(tc.argumentsJSON)
        ))
    })
}

func normalizeAssistantContent(_ content: inout [MessageContent]) {
    let existingThinking = joinedThinking(in: content)
    let text = joinedText(in: content)
    if !existingThinking.isEmpty, text.isEmpty {
        normalizeStructuredReasoning(&content, reasoning: existingThinking)
        return
    }
    normalizeInlineReasoning(&content, text: text)
}

private func normalizeStructuredReasoning(_ content: inout [MessageContent], reasoning: String) {
    let extracted = extractStructuredFallback(from: reasoning)
    guard extracted.hasThinking, !extracted.mainContent.isEmpty else { return }
    content = normalizedBlocks(extracted: extracted, trailing: nonTextThinkingBlocks(in: content))
}

private func normalizeInlineReasoning(_ content: inout [MessageContent], text: String) {
    guard !content.contains(where: isThinkingBlock) else { return }
    let extracted = ThinkingContentExtractor.extract(from: text)
    guard extracted.hasThinking else { return }
    content = normalizedBlocks(extracted: extracted, trailing: nonTextThinkingBlocks(in: content))
}

private func normalizedBlocks(
    extracted: ThinkingContentExtractor.Result,
    trailing: [MessageContent]
) -> [MessageContent] {
    var normalized: [MessageContent] = [.thinking(ThinkingContent(thinking: extracted.thinking))]
    if !extracted.mainContent.isEmpty {
        normalized.append(.text(TextContent(text: extracted.mainContent)))
    }
    normalized.append(contentsOf: trailing)
    return normalized
}

private func joinedThinking(in content: [MessageContent]) -> String {
    content.compactMap { block -> String? in
        if case let .thinking(value) = block {
            return value.thinking
        }
        return nil
    }.joined(separator: "")
}

private func joinedText(in content: [MessageContent]) -> String {
    content.compactMap { block -> String? in
        if case let .text(value) = block {
            return value.text
        }
        return nil
    }.joined(separator: "")
}

private func isThinkingBlock(_ block: MessageContent) -> Bool {
    if case .thinking = block {
        return true
    }
    return false
}

private func nonTextThinkingBlocks(in content: [MessageContent]) -> [MessageContent] {
    content.filter { block in
        switch block {
        case .text, .thinking:
            false
        case .toolCall, .image:
            true
        }
    }
}

func extractStructuredFallback(from reasoning: String) -> ThinkingContentExtractor.Result {
    if let heuristic = heuristicThinkingExtract(from: reasoning) {
        return heuristic
    }

    let extracted = ThinkingContentExtractor.extract(from: reasoning)
    if extracted.hasThinking || !extracted.mainContent.isEmpty {
        return extracted
    }

    return ThinkingContentExtractor.Result(thinking: "", mainContent: reasoning, hasThinking: false)
}

func heuristicThinkingExtract(from content: String) -> ThinkingContentExtractor.Result? {
    let lines = content.components(separatedBy: "\n")
    guard lines.count > 3 else { return nil }

    let firstLines = lines.prefix(5).joined(separator: "\n").lowercased()
    let thinkingStarters = [
        "thinking process:",
        "let me think",
        "step-by-step",
        "1.  **analyze",
        "1.  *analyze",
        "1. analyze"
    ]
    guard thinkingStarters.contains(where: { firstLines.contains($0) }) else {
        return nil
    }

    let strongAnswerMarkers = [
        "the answer is ",
        "the answer: ",
        "the answer should be ",
        "the result is ",
        "so, the answer",
        "therefore, the answer",
        "in conclusion,",
        "final answer",
        "**answer:**",
        "**answer is**"
    ]

    for i in stride(from: lines.count - 1, through: 0, by: -1) {
        let line = lines[i].trimmingCharacters(in: .whitespaces)
        let lower = line.lowercased()
        if
            lower.hasPrefix("1.") || lower.hasPrefix("2.") || lower.hasPrefix("3.") || lower.hasPrefix("4.") || lower
                .hasPrefix("5.")
        {
            continue
        }
        if strongAnswerMarkers.contains(where: { lower.contains($0) }) {
            let thinking = lines[0 ..< i].joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let main = lines[i...].joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !main.isEmpty {
                return ThinkingContentExtractor.Result(thinking: thinking, mainContent: main, hasThinking: true)
            }
        }
    }

    return nil
}
