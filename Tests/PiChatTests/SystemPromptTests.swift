import Foundation
@testable import PiChat
import Testing

struct SystemPromptTests {
    /// Mirrors the rendering logic in AgentViewModel.send() so we can test it
    /// without spinning up an agent.
    private func renderedPrompt(
        base: String = "You are a helpful assistant.",
        modelID: String,
        projectPath: String? = nil
    ) -> String {
        let scaffolding = ModelScaffolding.detect(for: modelID)
        let format = ModelFormatConfig.detect(for: modelID)
        var prompt = base
        if !format.supportsReasoningContent {
            prompt += "\n<think>brief reasoning</think>\nyour final answer"
        }
        return ProjectContext.buildSystemPrompt(
            base: prompt,
            projectPath: projectPath,
            guidance: scaffolding.promptAddendum
        )
    }

    @Test @MainActor
    func `prompt order is base then think instruction then runtime block`() {
        let base = "You are a helpful assistant."
        let prompt = renderedPrompt(base: base, modelID: "meta-llama/Llama-3-8B-Instruct", projectPath: "/tmp/App")

        let baseIndex = prompt.range(of: base)?.lowerBound
        let thinkIndex = prompt.range(of: "<think>")?.lowerBound
        let runtimeIndex = prompt.range(of: "Runtime: PiChat agent")?.lowerBound

        #expect(baseIndex != nil)
        #expect(thinkIndex != nil)
        #expect(runtimeIndex != nil)
        if let baseIndex, let thinkIndex, let runtimeIndex {
            #expect(baseIndex < thinkIndex)
            #expect(thinkIndex < runtimeIndex)
        }
    }

    @Test @MainActor
    func `think instruction injected for non reasoning models`() {
        let prompt = renderedPrompt(modelID: "meta-llama/Llama-3-8B-Instruct")
        #expect(
            prompt.contains("<think>"),
            "Non-reasoning models should get think instruction"
        )
    }

    @Test @MainActor
    func `think instruction not injected for qwen 3`() {
        let prompt = renderedPrompt(modelID: "mlx-community/Qwen3.8-27B-4bit")
        #expect(
            !prompt.contains("<think>"),
            "Qwen3 uses native reasoning_content, should not get think instruction"
        )
    }

    @Test @MainActor
    func `local model prompt carries guided scaffolding`() {
        let prompt = renderedPrompt(modelID: "mlx-community/Qwen3.8-27B-4bit")

        #expect(prompt.contains(ModelScaffolding.guidedAddendum))
        #expect(prompt.contains("Guidance for this model:"))
    }

    @Test @MainActor
    func `frontier model prompt stays descriptive`() {
        let prompt = renderedPrompt(modelID: "Openrouter/anthropic/claude-sonnet-4.6")

        #expect(!prompt.contains("Guidance for this model:"))
        #expect(ModelScaffolding.detect(for: "Openrouter/anthropic/claude-sonnet-4.6").promptAddendum.isEmpty)
    }

    @Test @MainActor
    func `think instruction not injected for phi`() {
        let prompt = renderedPrompt(modelID: "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit")
        #expect(
            !prompt.contains("<think>"),
            "Phi uses native reasoning_content, should not get think instruction"
        )
    }

    @Test @MainActor
    func `phi model uses native reasoning content`() {
        let format = ModelFormatConfig.detect(for: "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit")
        #expect(format.supportsReasoningContent, "Phi should use native reasoning_content")
    }

    @Test @MainActor
    func `glm model supports reasoning content`() {
        let format = ModelFormatConfig.detect(for: "lmstudio-community/GLM-4.7-Flash-MLX-6bit")
        #expect(format.supportsReasoningContent, "GLM supports reasoning_content (verified: 115 chars)")
    }

    @Test @MainActor
    func `glm 51 model supports and requires reasoning content`() {
        let format = ModelFormatConfig.detect(for: "Nvidia/z-ai/glm-5.1")
        #expect(format.supportsReasoningContent, "GLM-5.1 now emits reasoning_content when include_reasoning=true")
        #expect(
            format.requiresReasoningContent,
            "GLM-5.1 requires include_reasoning=true to separate thinking from answer"
        )
    }

    @Test @MainActor
    func `qwen model supports and requires reasoning content`() {
        // Confirmed via live curl: Qwen3.x emits reasoning_content chunks followed by
        // content chunks when include_reasoning: true is sent.  Both flags must be true
        // so the thinking bubble is populated and the system prompt hint is suppressed.
        let format = ModelFormatConfig.detect(for: "mlx-community/Qwen3.8-27B-4bit")
        #expect(format.supportsReasoningContent, "Qwen3.x emits reasoning_content when include_reasoning is set")
        #expect(
            format.requiresReasoningContent,
            "Qwen3.x always requests include_reasoning: true for the thinking bubble"
        )
    }

    @Test @MainActor
    func `kimi model supports and requires reasoning content`() {
        let format = ModelFormatConfig.detect(for: "moonshotai/Kimi-K2-Instruct")
        #expect(format.supportsReasoningContent, "Kimi routes thinking via reasoning_content channel")
        #expect(format.requiresReasoningContent, "Kimi requires include_reasoning: true to split thinking from answer")
    }

    @Test @MainActor
    func `kimi via open router does not require reasoning content`() {
        let format = ModelFormatConfig.detect(for: "Openrouter/moonshotai/kimi-k2.6")
        #expect(!format.supportsReasoningContent, "Kimi via OpenRouter has no reasoning_content channel")
        #expect(!format.requiresReasoningContent, "Kimi via OpenRouter must not receive include_reasoning")
    }

    @Test @MainActor
    func `deepseek R 1 model supports and requires reasoning content`() {
        let format = ModelFormatConfig.detect(for: "deepseek-ai/DeepSeek-R1")
        #expect(format.supportsReasoningContent, "DeepSeek-R1 emits reasoning_content when include_reasoning is set")
        #expect(format.requiresReasoningContent, "DeepSeek-R1 requires include_reasoning: true")
    }

    @Test @MainActor
    func `deepseek V 4 model supports and requires reasoning content`() {
        let format = ModelFormatConfig.detect(for: "deepseek-ai/DeepSeek-V4-Pro")
        #expect(format.supportsReasoningContent, "DeepSeek-V4 emits reasoning_content when include_reasoning is set")
        #expect(format.requiresReasoningContent, "DeepSeek-V4 requires include_reasoning: true")
    }

    @Test @MainActor
    func `deepseek V 4 flash via direct API supports reasoning content`() {
        let format = ModelFormatConfig.detect(for: "DeepSeek/deepseek-v4-flash")
        #expect(format.supportsReasoningContent, "DeepSeek-V4-Flash via direct API returns reasoning_content")
        #expect(format.requiresReasoningContent, "DeepSeek-V4-Flash via direct API requires include_reasoning: true")
    }

    @Test @MainActor
    func `deepseek V 4 flash via proxy does not support reasoning content`() {
        let format = ModelFormatConfig.detect(for: "OpenCode-Go/deepseek-v4-flash")
        #expect(!format.supportsReasoningContent, "DeepSeek-V4-Flash via proxy has no reasoning_content channel")
        #expect(
            !format.requiresReasoningContent,
            "DeepSeek-V4-Flash via proxy must not receive include_reasoning: true"
        )
    }

    @Test @MainActor
    func `minimax model supports and requires reasoning content`() {
        let format = ModelFormatConfig.detect(for: "minimax-m2.5")
        #expect(format.supportsReasoningContent, "MiniMax emits reasoning_content")
        #expect(format.requiresReasoningContent, "MiniMax requires include_reasoning: true")
    }

    @Test @MainActor
    func `minimax model detects multiple versions`() {
        #expect(ModelFormatConfig.detect(for: "MiniMax-m2.7").requiresReasoningContent)
        #expect(ModelFormatConfig.detect(for: "minimax-m2.5").requiresReasoningContent)
    }

    @Test @MainActor
    func `minimax provider route does not require reasoning content`() {
        let format = ModelFormatConfig.detect(for: "Nvidia/minimaxai/minimax-m3")
        #expect(!format.supportsReasoningContent, "MiniMax provider route rejects include_reasoning")
        #expect(!format.requiresReasoningContent, "MiniMax provider route must not receive include_reasoning")
    }

    @Test @MainActor
    func `grok model supports and requires reasoning content`() {
        let format = ModelFormatConfig.detect(for: "x-ai/grok-3.4")
        #expect(format.supportsReasoningContent, "Grok emits reasoning_content")
        #expect(format.requiresReasoningContent, "Grok requires include_reasoning: true")
    }

    @Test @MainActor
    func `claude model uses native tool calls without reasoning`() {
        let format = ModelFormatConfig.detect(for: "anthropic/claude-sonnet-4.6")
        #expect(!format.supportsReasoningContent, "Claude via OpenRouter has no reasoning_content")
        #expect(!format.requiresReasoningContent, "Claude should not receive include_reasoning")
    }

    @Test @MainActor
    func `sonnet model detected as claude`() {
        let format = ModelFormatConfig.detect(for: "openrouter/sonnet-4.6")
        #expect(!format.supportsReasoningContent)
    }

    @Test @MainActor
    func `mimo model supports and requires reasoning content`() {
        let format = ModelFormatConfig.detect(for: "OpenCode-Go/MiMo-V2.5-Pro")
        #expect(format.supportsReasoningContent, "MiMo emits reasoning_content")
        #expect(format.requiresReasoningContent, "MiMo requires include_reasoning: true")
    }

    @Test @MainActor
    func `glm 5 non 51 model supports reasoning content`() {
        let format = ModelFormatConfig.detect(for: "Openrouter/z-ai/glm-5")
        #expect(format.supportsReasoningContent, "GLM-5 (non-5.1) uses reasoning_content like GLM-4")
        #expect(format.requiresReasoningContent, "GLM-5 requires include_reasoning: true")
    }

    @Test @MainActor
    func `glm 5 detects multiple variants`() {
        #expect(ModelFormatConfig.detect(for: "infini-ai/glm-5").requiresReasoningContent)
        #expect(ModelFormatConfig.detect(for: "Nvidia/z-ai/glm5").requiresReasoningContent, "glm5 (no hyphen) variant")
        #expect(ModelFormatConfig.detect(for: "Openrouter/z-ai/glm-5-turbo").requiresReasoningContent)
        #expect(ModelFormatConfig.detect(for: "Pro/zai-org/GLM-5").supportsReasoningContent)
        #expect(ModelFormatConfig.detect(for: "OpenCode Go/glm-5").supportsReasoningContent)
    }

    @Test @MainActor
    func `deepseek V 3 model supports and requires reasoning content`() {
        let format = ModelFormatConfig.detect(for: "deepseek-ai/DeepSeek-V3")
        #expect(format.supportsReasoningContent, "DeepSeek-V3 emits reasoning_content")
        #expect(format.requiresReasoningContent, "DeepSeek-V3 requires include_reasoning: true")
    }

    @Test @MainActor
    func `deepseek V 3 detects multiple variants`() {
        #expect(ModelFormatConfig.detect(for: "deepseek-ai/DeepSeek-V3.1-Terminus").requiresReasoningContent)
        #expect(ModelFormatConfig.detect(for: "deepseek-ai/DeepSeek-V3.2").requiresReasoningContent)
        #expect(ModelFormatConfig.detect(for: "Openrouter/deepseek/deepseek-chat-v3-0324").requiresReasoningContent)
        #expect(ModelFormatConfig.detect(for: "infini-ai/deepseek-v3.2").supportsReasoningContent)
        #expect(ModelFormatConfig.detect(for: "infini-ai/deepseek-v3.2-thinking").supportsReasoningContent)
    }

    @Test @MainActor
    func `nemotron model supports and requires reasoning content`() {
        let format = ModelFormatConfig.detect(for: "lmstudio-community/NVIDIA-Nemotron-3-Nano-30B-A3B-MLX-4bit")
        #expect(format.supportsReasoningContent, "Nemotron emits reasoning_content")
        #expect(format.requiresReasoningContent, "Nemotron requires include_reasoning: true")
    }

    @Test @MainActor
    func `nemotron remote via open router does not require reasoning content`() {
        // OpenRouter does not pass include_reasoning to upstream, so Nemotron
        // via OpenRouter returns no reasoning_content — treat as standard model.
        let format = ModelFormatConfig.detect(for: "Openrouter/nvidia/nemotron-3-ultra-550b-a55b")
        #expect(!format.supportsReasoningContent, "Nemotron via OpenRouter has no reasoning_content channel")
        #expect(!format.requiresReasoningContent, "Nemotron via OpenRouter must not receive include_reasoning")
    }

    @Test @MainActor
    func `nemotron local model supports and requires reasoning content`() {
        let format = ModelFormatConfig.detect(for: "lmstudio-community/NVIDIA-Nemotron-3-Nano-30B-A3B-MLX-4bit")
        #expect(format.supportsReasoningContent, "Local Nemotron emits reasoning_content via .thinking blocks")
        #expect(format.requiresReasoningContent, "Local Nemotron requires include_reasoning: true")
    }

    @Test @MainActor
    func `local gemma 4 model does not use reasoning content`() {
        let format = ModelFormatConfig.detect(for: "mlx-community/gemma-4-12B-it-8bit")
        #expect(!format.supportsReasoningContent, "Local Gemma-4 routes stream plain content")
        #expect(!format.requiresReasoningContent, "Local Gemma-4 routes must not receive include_reasoning")
    }

    @Test @MainActor
    func `remote gemma 4 model supports and requires reasoning content`() {
        let format = ModelFormatConfig.detect(for: "Openrouter/google/gemma-4-31b-it")
        #expect(format.supportsReasoningContent, "Remote Gemma-4 thinking routes emit reasoning_content")
        #expect(format.requiresReasoningContent, "Remote Gemma-4 thinking routes require include_reasoning")
    }

    @Test @MainActor
    func `unknown model defaults to no reasoning content`() {
        let format = ModelFormatConfig.detect(for: "meta-llama/Llama-3-8B-Instruct")
        #expect(!format.supportsReasoningContent, "Unknown model should default to no reasoning_content support")
        #expect(!format.requiresReasoningContent, "Unknown model should not require include_reasoning")
    }
}
