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
        #expect(format.toolCallStrategy is NativeToolCallStrategy, "DeepSeek-V4-Flash uses native tool calls")
    }

    @Test @MainActor
    func minimaxModelSupportsAndRequiresReasoningContent() {
        let format = ModelFormatConfig.detect(for: "minimax-m2.5")
        #expect(format.supportsReasoningContent, "MiniMax emits reasoning_content")
        #expect(format.requiresReasoningContent, "MiniMax requires include_reasoning: true")
        #expect(format.toolCallStrategy is NativeToolCallStrategy, "MiniMax uses native tool calls")
    }

    @Test @MainActor
    func minimaxModelDetectsMultipleVersions() {
        #expect(ModelFormatConfig.detect(for: "MiniMax-m2.7").requiresReasoningContent)
        #expect(ModelFormatConfig.detect(for: "minimax-m2.5").requiresReasoningContent)
    }

    @Test @MainActor
    func grokModelSupportsAndRequiresReasoningContent() {
        let format = ModelFormatConfig.detect(for: "x-ai/grok-3.4")
        #expect(format.supportsReasoningContent, "Grok emits reasoning_content")
        #expect(format.requiresReasoningContent, "Grok requires include_reasoning: true")
        #expect(format.toolCallStrategy is NativeToolCallStrategy, "Grok uses native tool calls")
    }

    @Test @MainActor
    func claudeModelUsesNativeToolCallsWithoutReasoning() {
        let format = ModelFormatConfig.detect(for: "anthropic/claude-sonnet-4.6")
        #expect(!format.supportsReasoningContent, "Claude via OpenRouter has no reasoning_content")
        #expect(!format.requiresReasoningContent, "Claude should not receive include_reasoning")
        #expect(format.toolCallStrategy is NativeToolCallStrategy, "Claude uses native tool calls via OpenRouter")
    }

    @Test @MainActor
    func sonnetModelDetectedAsClaude() {
        let format = ModelFormatConfig.detect(for: "openrouter/sonnet-4.6")
        #expect(!format.supportsReasoningContent)
        #expect(format.toolCallStrategy is NativeToolCallStrategy)
    }

    @Test @MainActor
    func lingFlashModelSupportsReasoningContent() {
        let format = ModelFormatConfig.detect(for: "siliconflow/Ling-flash-2.0")
        #expect(format.supportsReasoningContent, "Ling-flash emits reasoning_content")
        #expect(format.requiresReasoningContent, "Ling-flash requires include_reasoning: true")
        #expect(format.toolCallStrategy is NativeToolCallStrategy, "Ling-flash uses native tool calls")
    }

    @Test @MainActor
    func mimoModelSupportsAndRequiresReasoningContent() {
        let format = ModelFormatConfig.detect(for: "OpenCode-Go/MiMo-V2.5-Pro")
        #expect(format.supportsReasoningContent, "MiMo emits reasoning_content")
        #expect(format.requiresReasoningContent, "MiMo requires include_reasoning: true")
        #expect(format.toolCallStrategy is NativeToolCallStrategy, "MiMo uses native tool calls")
    }

    @Test @MainActor
    func glm5Non51ModelSupportsReasoningContent() {
        let format = ModelFormatConfig.detect(for: "Openrouter/z-ai/glm-5")
        #expect(format.supportsReasoningContent, "GLM-5 (non-5.1) uses reasoning_content like GLM-4")
        #expect(format.requiresReasoningContent, "GLM-5 requires include_reasoning: true")
        #expect(format.toolCallStrategy is NativeToolCallStrategy, "GLM-5 uses native tool calls")
    }

    @Test @MainActor
    func glm5DetectsMultipleVariants() {
        #expect(ModelFormatConfig.detect(for: "infini-ai/glm-5").requiresReasoningContent)
        #expect(ModelFormatConfig.detect(for: "Nvidia/z-ai/glm5").requiresReasoningContent, "glm5 (no hyphen) variant")
        #expect(ModelFormatConfig.detect(for: "Openrouter/z-ai/glm-5-turbo").requiresReasoningContent)
        #expect(ModelFormatConfig.detect(for: "SiliconFlow/Pro/zai-org/GLM-5").supportsReasoningContent)
        #expect(ModelFormatConfig.detect(for: "OpenCode Go/glm-5").supportsReasoningContent)
    }

    @Test @MainActor
    func deepseekV3ModelSupportsAndRequiresReasoningContent() {
        let format = ModelFormatConfig.detect(for: "deepseek-ai/DeepSeek-V3")
        #expect(format.supportsReasoningContent, "DeepSeek-V3 emits reasoning_content")
        #expect(format.requiresReasoningContent, "DeepSeek-V3 requires include_reasoning: true")
        #expect(format.toolCallStrategy is NativeToolCallStrategy, "DeepSeek V3 uses native tool calls")
    }

    @Test @MainActor
    func deepseekV3DetectsMultipleVariants() {
        #expect(ModelFormatConfig.detect(for: "deepseek-ai/DeepSeek-V3.1-Terminus").requiresReasoningContent)
        #expect(ModelFormatConfig.detect(for: "deepseek-ai/DeepSeek-V3.2").requiresReasoningContent)
        #expect(ModelFormatConfig.detect(for: "Openrouter/deepseek/deepseek-chat-v3-0324").requiresReasoningContent)
        #expect(ModelFormatConfig.detect(for: "infini-ai/deepseek-v3.2").supportsReasoningContent)
        #expect(ModelFormatConfig.detect(for: "infini-ai/deepseek-v3.2-thinking").supportsReasoningContent)
    }

    @Test @MainActor
    func unknownModelDefaultsToNoReasoningContent() {
        let format = ModelFormatConfig.detect(for: "meta-llama/Llama-3-8B-Instruct")
        #expect(!format.supportsReasoningContent, "Unknown model should default to no reasoning_content support")
        #expect(!format.requiresReasoningContent, "Unknown model should not require include_reasoning")
    }
}
