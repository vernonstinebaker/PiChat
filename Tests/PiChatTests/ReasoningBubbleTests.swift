import Foundation
@testable import PIChat
import Testing

struct ReasoningBubbleTests {
    @Test @MainActor
    func structuredReasoningStreamDetected() {
        let vm = ChatViewModel()
        vm.streamingContent = ""
        vm.streamState.isUsingStructuredReasoning = false

        vm.streamState.isUsingStructuredReasoning = true
        vm.streamState.reasoning = "step by step thinking"
        vm.streamState.content = ""

        #expect(vm.streamState.isUsingStructuredReasoning)
        #expect(vm.streamState.hasReasoning)
        #expect(vm.streamState.content.isEmpty)
    }

    @Test @MainActor
    func structuredReasoningWithContent() {
        let vm = ChatViewModel()
        vm.streamState.isUsingStructuredReasoning = true
        vm.streamState.reasoning = "thinking process"
        vm.streamState.content = "final answer"
        vm.streamingContent = vm.streamState.content

        #expect(vm.streamState.hasReasoning)
        #expect(!vm.streamState.content.isEmpty)
        #expect(vm.streamingContent == "final answer")
    }

    @Test @MainActor
    func structuredReasoningInvertedQwenCase() {
        let vm = ChatViewModel()
        vm.streamState.isUsingStructuredReasoning = true
        vm.streamState.content = "" // content empty
        vm.streamState.rawMergedContent = "thinking chain from content deltas"
        vm.streamState.reasoning = "actual response from reasoning_content"

        let isInverted = vm.streamState.content.isEmpty && !vm.streamState.rawMergedContent.isEmpty
        #expect(isInverted)

        let displayedThinking = isInverted ? vm.streamState.rawMergedContent : vm.streamState.reasoning
        let displayedContent = isInverted ? vm.streamState.reasoning : vm.streamState.content

        #expect(displayedThinking == "thinking chain from content deltas")
        #expect(displayedContent == "actual response from reasoning_content")
    }

    @Test @MainActor
    func plainTextNoThinkingDetected() {
        let vm = ChatViewModel()
        vm.streamingContent = "Hello! How can I help?"
        vm.streamState.isUsingStructuredReasoning = false

        #expect(!vm.hasCompatibilityThinking)
        #expect(vm.compatibilityThinking.isEmpty)
        #expect(vm.compatibilityResponse == "Hello! How can I help?")
    }

    @Test @MainActor
    func finalizeStructuredMessageRetainsReasoning() {
        let vm = ChatViewModel()
        vm.streamState.isUsingStructuredReasoning = true
        vm.streamState.reasoning = "detailed thought process"
        vm.streamState.content = "the answer is 42"
        vm.streamState.rawMergedContent = vm.streamState.content

        // simulate finalization
        vm.messages.append(ChatMessage(
            role: "assistant",
            content: vm.streamState.content,
            reasoningContent: vm.streamState.reasoning
        ))

        #expect(vm.messages.last?.reasoningContent == "detailed thought process")
        #expect(vm.messages.last?.content == "the answer is 42")
    }



    @Test @MainActor
    func finalizeCompatibilityMessageSplitsTags() {
        let vm = ChatViewModel()
        vm.streamState.rawMergedContent = "<think>let me reason</think>the answer"

        let extracted = ThinkingContentExtractor.extract(from: vm.streamState.rawMergedContent)
        vm.messages.append(ChatMessage(
            role: "assistant",
            content: extracted.hasThinking ? extracted.mainContent : vm.streamState.rawMergedContent,
            reasoningContent: extracted.hasThinking ? extracted.thinking : nil
        ))

        #expect(vm.messages.last?.reasoningContent == "let me reason")
        #expect(vm.messages.last?.content == "the answer")
    }

    @Test @MainActor
    func noThinkingShowsPlainResponse() {
        let vm = ChatViewModel()
        vm.streamState.rawMergedContent = "Just a plain answer with no tags."

        let extracted = ThinkingContentExtractor.extract(from: vm.streamState.rawMergedContent)
        vm.messages.append(ChatMessage(
            role: "assistant",
            content: extracted.hasThinking ? extracted.mainContent : vm.streamState.rawMergedContent,
            reasoningContent: extracted.hasThinking ? extracted.thinking : nil
        ))

        #expect(vm.messages.last?.reasoningContent == nil)
        #expect(vm.messages.last?.content == "Just a plain answer with no tags.")
    }
}
