import Foundation
import Testing
import PIChat

struct ThinkingContentExtractorTests {
    @Test
    func testExtractsStandardThinkTags() {
        let text = "<think>I need to reason about this\nstep by step</think>\nThe answer is 42."
        let result = ThinkingContentExtractor.extract(from: text)
        #expect(result.hasThinking)
        #expect(result.thinking == "I need to reason about this\nstep by step")
        #expect(result.mainContent == "The answer is 42.")
    }

    @Test
    func testFallbackClosingTagOnly() {
        let text = "Raw thinking that missed the opening tag</think>\nFinal response."
        let result = ThinkingContentExtractor.extract(from: text)
        #expect(result.hasThinking)
        #expect(result.thinking == "Raw thinking that missed the opening tag")
        #expect(result.mainContent == "Final response.")
    }

    @Test
    func testNoTagsReturnsAllContent() {
        let text = "Plain response with no thinking."
        let result = ThinkingContentExtractor.extract(from: text)
        #expect(!result.hasThinking)
        #expect(result.mainContent == "Plain response with no thinking.")
        #expect(result.thinking.isEmpty)
    }

    @Test
    func testOnlyOpeningTagNoClosingTag() {
        let text = "<think>thinking started but never closed"
        let result = ThinkingContentExtractor.extract(from: text)
        #expect(!result.hasThinking)
        #expect(result.mainContent == "<think>thinking started but never closed")
    }

    @Test
    func testEmptyContent() {
        let result = ThinkingContentExtractor.extract(from: "")
        #expect(!result.hasThinking)
        #expect(result.mainContent.isEmpty)
    }
}

struct ChatViewModelTests {
    @Test @MainActor
    func testInitialState() {
        let vm = ChatViewModel()
        #expect(vm.messages.isEmpty)
        #expect(!vm.isStreaming)
        #expect(vm.streamingContent.isEmpty)
        #expect(vm.lastError == nil)
    }

    @Test @MainActor
    func testClearConversation() {
        let vm = ChatViewModel()
        vm.messages = [ChatMessage(role: "user", content: "hello")]
        vm.lastError = "error"
        vm.clearConversation()
        #expect(vm.messages.isEmpty)
        #expect(vm.lastError == nil)
        #expect(!vm.isStreaming)
    }

    @Test
    func testAssistantStreamStateDefault() {
        let state = AssistantStreamState()
        #expect(!state.hasReasoning)
        #expect(!state.isUsingStructuredReasoning)
        #expect(state.reasoning.isEmpty)
        #expect(state.content.isEmpty)
    }

    @Test
    func testAssistantStreamStateReset() {
        var state = AssistantStreamState()
        state.reasoning = "thinking"
        state.content = "response"
        state.isUsingStructuredReasoning = true
        state.rawMergedContent = "raw"

        state.reset()

        #expect(state.reasoning.isEmpty)
        #expect(state.content.isEmpty)
        #expect(state.rawMergedContent.isEmpty)
        #expect(!state.isUsingStructuredReasoning)
    }
}
