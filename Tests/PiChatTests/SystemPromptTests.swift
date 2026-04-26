import Foundation
@testable import PIChat
import Testing

struct SystemPromptTests {
    @Test @MainActor
    func thinkInstructionPresentForGmlModel() {
        let vm = ChatViewModel()
        vm.selectedModel = "lmstudio-community/GLM-4.7-Flash-MLX-6bit"
        vm.systemPrompt = "You are helpful."

        let messages = vm.buildSystemMessages()
        #expect(messages.count == 1)
        #expect(messages[0].role == "system")
        #expect(
            messages[0].content.contains("<think>brief reasoning</think>"),
            "GLM models should get think instruction"
        )
    }

    @Test @MainActor
    func thinkInstructionPresentForQwenModel() {
        let vm = ChatViewModel()
        vm.selectedModel = "mlx-community/Qwen3.6-27B-8bit"
        vm.systemPrompt = "You are helpful."

        let messages = vm.buildSystemMessages()
        #expect(
            messages[0].content.contains("<think>brief reasoning</think>"),
            "Qwen models should get think instruction"
        )
    }

    @Test @MainActor
    func thinkInstructionAbsentForPhiModel() {
        let vm = ChatViewModel()
        vm.selectedModel = "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit"
        vm.systemPrompt = "You are helpful."

        let messages = vm.buildSystemMessages()
        #expect(
            !messages[0].content.contains("<think>brief reasoning</think>"),
            "Phi models with native reasoning_content should NOT get think instruction"
        )
    }

    @Test @MainActor
    func thinkInstructionAbsentWhenIncludeExtraFalse() {
        let vm = ChatViewModel()
        vm.selectedModel = "mlx-community/Qwen3.6-27B-8bit"
        vm.systemPrompt = "You are helpful."

        let messages = vm.buildSystemMessages(includeExtra: false)
        #expect(
            !messages[0].content.contains("<think>brief reasoning</think>"),
            "sendAgent should not inject think instruction"
        )
    }

    @Test @MainActor
    func fullPipelineStreamingDetection() {
        let vm = ChatViewModel()
        vm.streamingContent = "<think>I need to check the file first</think>\nThe file contains AGENTS.md which defines the project."

        #expect(vm.hasCompatibilityThinking)
        #expect(vm.compatibilityThinking.contains("I need to check"))
        #expect(vm.compatibilityResponse.contains("AGENTS.md"))
    }

    @Test @MainActor
    func finalMessageSplitsThinking() {
        let msg = ChatMessage(
            role: "assistant",
            content: "<think>step 1 then step 2</think>Final answer here."
        )
        let extracted = ThinkingContentExtractor.extract(from: msg.content)
        #expect(extracted.hasThinking)
        #expect(extracted.thinking == "step 1 then step 2")
        #expect(extracted.mainContent == "Final answer here.")
    }

    @Test @MainActor
    func finalMessageNoThinking() {
        let msg = ChatMessage(
            role: "assistant",
            content: "Hello! How can I help you?"
        )
        let extracted = ThinkingContentExtractor.extract(from: msg.content)
        #expect(!extracted.hasThinking)
        #expect(extracted.mainContent == "Hello! How can I help you?")
    }
}
