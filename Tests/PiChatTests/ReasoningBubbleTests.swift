import Foundation
@testable import PiChat
import Testing

struct ReasoningBubbleTests {
    @Test
    func `finalize structured message retains reasoning`() {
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
    func `finalize compatibility message splits tags`() {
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
    func `no thinking shows plain response`() {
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
