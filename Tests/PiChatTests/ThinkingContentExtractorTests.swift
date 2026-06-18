import Foundation
import PiChat
import Testing

struct ThinkingContentExtractorTests {
    @Test
    func `extracts standard think tags`() {
        let text = "<think>I need to reason about this\nstep by step</think>\nThe answer is 42."
        let result = ThinkingContentExtractor.extract(from: text)
        #expect(result.hasThinking)
        #expect(result.thinking == "I need to reason about this\nstep by step")
        #expect(result.mainContent == "The answer is 42.")
    }

    @Test
    func `fallback closing tag only`() {
        let text = "Raw thinking that missed the opening tag</think>\nFinal response."
        let result = ThinkingContentExtractor.extract(from: text)
        #expect(result.hasThinking)
        #expect(result.thinking == "Raw thinking that missed the opening tag")
        #expect(result.mainContent == "Final response.")
    }

    @Test
    func `no tags returns all content`() {
        let text = "Plain response with no thinking."
        let result = ThinkingContentExtractor.extract(from: text)
        #expect(!result.hasThinking)
        #expect(result.mainContent == "Plain response with no thinking.")
        #expect(result.thinking.isEmpty)
    }

    @Test
    func `only opening tag no closing tag`() {
        let text = "<think>thinking started but never closed"
        let result = ThinkingContentExtractor.extract(from: text)
        #expect(result.hasThinking)
        #expect(result.thinking == "thinking started but never closed")
        #expect(result.mainContent.isEmpty)
    }
}
