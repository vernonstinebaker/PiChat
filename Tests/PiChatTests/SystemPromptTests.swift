import Foundation
@testable import PIChat
import Testing

struct SystemPromptTests {
    @Test @MainActor
    func thinkInstructionInjectedForNonReasoningModels() {
        // Use a model that does not have native reasoning_content support.
        let vm = ChatViewModel()
        vm.selectedModel = "meta-llama/Llama-3-8B-Instruct"
        vm.systemPrompt = "You are helpful."
        let messages = vm.buildSystemMessages()
        #expect(
            messages[0].content.contains("<think>"),
            "Non-reasoning models should get think instruction"
        )
    }

    @Test @MainActor
    func thinkInstructionNotInjectedForQwen3() {
        // Qwen3.x natively emits reasoning_content — no <think> hint needed.
        let vm = ChatViewModel()
        vm.selectedModel = "mlx-community/Qwen3.6-27B-8bit"
        vm.systemPrompt = "You are helpful."
        let messages = vm.buildSystemMessages()
        #expect(
            !messages[0].content.contains("<think>"),
            "Qwen3 uses native reasoning_content, should not get think instruction"
        )
    }

    @Test @MainActor
    func thinkInstructionNotInjectedForPhi() {
        let vm = ChatViewModel()
        vm.selectedModel = "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit"
        vm.systemPrompt = "You are helpful."
        let messages = vm.buildSystemMessages()
        #expect(
            !messages[0].content.contains("<think>"),
            "Phi uses native reasoning_content, should not get think instruction"
        )
    }

    @Test @MainActor
    func phiModelUsesNativeReasoningContent() {
        let format = ModelFormatConfig.detect(for: "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit")
        #expect(format.supportsReasoningContent, "Phi should use native reasoning_content")
    }

    @Test @MainActor
    func glmModelSupportsReasoningContent() {
        let format = ModelFormatConfig.detect(for: "lmstudio-community/GLM-4.7-Flash-MLX-6bit")
        #expect(format.supportsReasoningContent, "GLM supports reasoning_content (verified: 115 chars)")
    }

    @Test @MainActor
    func glm51ModelDoesNotRequireReasoningContent() {
        let format = ModelFormatConfig.detect(for: "Nvidia/z-ai/glm-5.1")
        #expect(!format.supportsReasoningContent, "GLM-5.1 currently returns plain content, not reasoning_content")
        #expect(!format.requiresReasoningContent, "GLM-5.1 tool streams break when include_reasoning=true is forced")
    }

    @Test @MainActor
    func qwenModelSupportsAndRequiresReasoningContent() {
        // Confirmed via live curl: Qwen3.x emits reasoning_content chunks followed by
        // content chunks when include_reasoning: true is sent.  Both flags must be true
        // so the thinking bubble is populated and the system prompt hint is suppressed.
        let format = ModelFormatConfig.detect(for: "mlx-community/Qwen3.6-27B-8bit")
        #expect(format.supportsReasoningContent, "Qwen3.x emits reasoning_content when include_reasoning is set")
        #expect(format.requiresReasoningContent, "Qwen3.x always requests include_reasoning: true for the thinking bubble")
    }

    @Test @MainActor
    func kimiModelSupportsAndRequiresReasoningContent() {
        let format = ModelFormatConfig.detect(for: "moonshotai/Kimi-K2-Instruct")
        #expect(format.supportsReasoningContent, "Kimi routes thinking via reasoning_content channel")
        #expect(format.requiresReasoningContent, "Kimi requires include_reasoning: true to split thinking from answer")
    }

    @Test @MainActor
    func deepseekR1ModelSupportsAndRequiresReasoningContent() {
        let format = ModelFormatConfig.detect(for: "deepseek-ai/DeepSeek-R1")
        #expect(format.supportsReasoningContent, "DeepSeek-R1 emits reasoning_content when include_reasoning is set")
        #expect(format.requiresReasoningContent, "DeepSeek-R1 requires include_reasoning: true")
    }

    @Test @MainActor
    func deepseekV4ModelSupportsAndRequiresReasoningContent() {
        let format = ModelFormatConfig.detect(for: "deepseek-ai/DeepSeek-V4-Pro")
        #expect(format.supportsReasoningContent, "DeepSeek-V4 emits reasoning_content when include_reasoning is set")
        #expect(format.requiresReasoningContent, "DeepSeek-V4 requires include_reasoning: true")
    }

    @Test @MainActor
    func deepseekV4FlashModelDoesNotRequireReasoningContent() {
        // SiliconFlow DeepSeek-V4-Flash returns zero reasoning_content chunks
        // even with include_reasoning: true — treat it like a standard model.
        let format = ModelFormatConfig.detect(for: "deepseek-ai/DeepSeek-V4-Flash")
        #expect(!format.supportsReasoningContent, "DeepSeek-V4-Flash has no reasoning_content channel")
        #expect(!format.requiresReasoningContent, "DeepSeek-V4-Flash must not receive include_reasoning: true")
    }

    @Test @MainActor
    func unknownModelDefaultsToNoReasoningContent() {
        let format = ModelFormatConfig.detect(for: "meta-llama/Llama-3-8B-Instruct")
        #expect(!format.supportsReasoningContent, "Unknown model should default to no reasoning_content support")
        #expect(!format.requiresReasoningContent, "Unknown model should not require include_reasoning")
    }
}
