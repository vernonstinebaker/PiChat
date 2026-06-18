import Foundation
import PiChat
import Testing

struct ThinkInstructionTests {
    @Test
    func `glm think instruction output`() async throws {
        try await withLiveServerLock {
            let model = "lmstudio-community/GLM-4.7-Flash-MLX-6bit"
            let result = try await liveStreamChat(
                modelID: model,
                messages: [
                    Message(role: .system, content: [.text(TextContent(text: "You are a helpful assistant."))]),
                    Message(role: .user, content: [.text(TextContent(text: "Hello!"))])
                ],
                maxTokens: 200
            )
            let content = result.content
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
