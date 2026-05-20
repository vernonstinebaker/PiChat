import Foundation
import PIChat
import Testing

struct ThinkingContentExtractorTests {
    @Test
    func extractsStandardThinkTags() {
        let text = "<think>I need to reason about this\nstep by step</think>\nThe answer is 42."
        let result = ThinkingContentExtractor.extract(from: text)
        #expect(result.hasThinking)
        #expect(result.thinking == "I need to reason about this\nstep by step")
        #expect(result.mainContent == "The answer is 42.")
    }

    @Test
    func fallbackClosingTagOnly() {
        let text = "Raw thinking that missed the opening tag</think>\nFinal response."
        let result = ThinkingContentExtractor.extract(from: text)
        #expect(result.hasThinking)
        #expect(result.thinking == "Raw thinking that missed the opening tag")
        #expect(result.mainContent == "Final response.")
    }

    @Test
    func noTagsReturnsAllContent() {
        let text = "Plain response with no thinking."
        let result = ThinkingContentExtractor.extract(from: text)
        #expect(!result.hasThinking)
        #expect(result.mainContent == "Plain response with no thinking.")
        #expect(result.thinking.isEmpty)
    }

    @Test
    func onlyOpeningTagNoClosingTag() {
        let text = "<think>thinking started but never closed"
        let result = ThinkingContentExtractor.extract(from: text)
        #expect(result.hasThinking)
        #expect(result.thinking == "thinking started but never closed")
        #expect(result.mainContent.isEmpty)
    }

    @Test @MainActor
    func compatibilityThinkingDetectedLive() {
        let vm = ChatViewModel()
        vm.streamingContent = "<think>I need to check the file\nLet me read it</think>\nThe file contains AGENTS.md."
        #expect(vm.hasCompatibilityThinking)
        #expect(vm.compatibilityThinking.contains("I need to check"))
        #expect(vm.compatibilityResponse == "The file contains AGENTS.md.")
    }

    @Test @MainActor
    func compatibilityThinkingPartialOpenTag() {
        let vm = ChatViewModel()
        vm.streamingContent = "<think>Still thinking..."
        #expect(vm.hasCompatibilityThinking)
        #expect(vm.compatibilityThinking == "Still thinking...")
        #expect(vm.compatibilityResponse.isEmpty)
    }

    @Test @MainActor
    func compatibilityThinkingMissingOpenTag() {
        let vm = ChatViewModel()
        vm.streamingContent = "Done thinking</think>\nHere is the answer."
        #expect(vm.hasCompatibilityThinking)
        #expect(vm.compatibilityThinking == "Done thinking")
        #expect(vm.compatibilityResponse == "Here is the answer.")
    }

    @Test @MainActor
    func compatibilityThinkingNotUsedForStructured() {
        let vm = ChatViewModel()
        vm.streamState.isUsingStructuredReasoning = true
        vm.streamingContent = "<think>This should be ignored</think>"
        #expect(!vm.hasCompatibilityThinking)
        #expect(vm.compatibilityThinking.isEmpty)
    }

    @Test @MainActor
    func noThinkingTagsPlainText() {
        let vm = ChatViewModel()
        vm.streamingContent = "Just a regular response without thinking."
        #expect(!vm.hasCompatibilityThinking)
        #expect(vm.compatibilityThinking.isEmpty)
    }
}

struct ChatViewModelTests {
    @Test @MainActor
    func initialState() {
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
    func assistantStreamStateDefault() {
        let state = AssistantStreamState()
        #expect(!state.hasReasoning)
        #expect(!state.isUsingStructuredReasoning)
        #expect(state.reasoning.isEmpty)
        #expect(state.content.isEmpty)
    }

    @Test
    func assistantStreamStateReset() {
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
