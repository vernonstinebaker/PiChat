import Foundation
@testable import PIChat
import Testing

struct SystemPromptTests {
    @Test @MainActor
    func systemPromptDoesNotInjectThinkInstruction() {
        let vm = ChatViewModel()
        vm.selectedModel = "lmstudio-community/GLM-4.7-Flash-MLX-6bit"
        vm.systemPrompt = "You are helpful."
        let messages = vm.buildSystemMessages()
        #expect(
            messages[0].content == "You are helpful.",
            "System prompt should not be modified with think instructions"
        )
    }

    @Test @MainActor
    func phiModelUsesNativeReasoningContent() {
        let format = ModelFormatConfig.detect(for: "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit")
        #expect(format.supportsReasoningContent, "Phi should use native reasoning_content")
    }

    @Test @MainActor
    func glmModelDoesNotSupportReasoningContent() {
        let format = ModelFormatConfig.detect(for: "lmstudio-community/GLM-4.7-Flash-MLX-6bit")
        #expect(!format.supportsReasoningContent, "GLM does not use native reasoning_content")
    }

    @Test @MainActor
    func qwenModelDoesNotSupportReasoningContent() {
        let format = ModelFormatConfig.detect(for: "mlx-community/Qwen3.6-27B-8bit")
        #expect(!format.supportsReasoningContent, "Qwen does not use native reasoning_content")
    }
}
