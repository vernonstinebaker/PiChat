import Foundation
import PIChat
import Testing

struct ThinkInstructionTests {
    @Test
    func glmThinkInstructionOutput() async throws {
        try await withLiveServerLock {
            let model = "lmstudio-community/GLM-4.7-Flash-MLX-6bit"
            let provider = try liveLLMProvider(.local)

            let req = ChatCompletionRequest(
                model: model,
                messages: [
                    ChatMessage(role: "system", content: "You are a helpful assistant."),
                    ChatMessage(role: "user", content: "Hello!")
                ],
                maxTokens: 200,
                thinkingEnabled: false
            )

            var content = ""
            for try await chunk in provider.stream(req) {
                if let c = chunk.deltaContent { content += c }
            }
            print("Response (\(content.count) chars): \(content)")

            let hasThink = content.contains("<think>") || content.contains("</think>")
            let parsed = ThinkingContentExtractor.extract(from: content)

            print("hasThink: \(hasThink), parsed.hasThinking: \(parsed.hasThinking)")
            print("parsed.thinking (\(parsed.thinking.count)): \(parsed.thinking)")
            print("parsed.main (\(parsed.mainContent.count)): \(parsed.mainContent)")

            #expect(!content.isEmpty, "Model should respond")
        }
    }
}
