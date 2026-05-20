import Foundation
@testable import PIChat
import Testing

struct ReasoningBubbleTests {
    @Test
    func finalizeStructuredMessageRetainsReasoning() {
        var messages: [ChatMessage] = []
        messages.append(ChatMessage(
            role: "assistant",
            content: "the answer is 42",
            reasoningContent: "detailed thought process"
        ))

        #expect(messages.last?.reasoningContent == "detailed thought process")
        #expect(messages.last?.content == "the answer is 42")
    }

    @Test
    func finalizeCompatibilityMessageSplitsTags() {
        let raw = "<think>let me reason</think>the answer"
        let extracted = ThinkingContentExtractor.extract(from: raw)
        var messages: [ChatMessage] = []
        messages.append(ChatMessage(
            role: "assistant",
            content: extracted.hasThinking ? extracted.mainContent : raw,
            reasoningContent: extracted.hasThinking ? extracted.thinking : nil
        ))

        #expect(messages.last?.reasoningContent == "let me reason")
        #expect(messages.last?.content == "the answer")
    }

    @Test
    func noThinkingShowsPlainResponse() {
        let raw = "Just a plain answer with no tags."
        let extracted = ThinkingContentExtractor.extract(from: raw)
        var messages: [ChatMessage] = []
        messages.append(ChatMessage(
            role: "assistant",
            content: extracted.hasThinking ? extracted.mainContent : raw,
            reasoningContent: extracted.hasThinking ? extracted.thinking : nil
        ))

        #expect(messages.last?.reasoningContent == nil)
        #expect(messages.last?.content == "Just a plain answer with no tags.")
    }
}
