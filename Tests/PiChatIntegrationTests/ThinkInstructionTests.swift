import Foundation
import Testing
import PIChat

private let serverURL = ProcessInfo.processInfo.environment["PICHAT_TEST_SERVER"] ?? "http://127.0.0.1:5801"

struct ThinkInstructionTests {
    @Test
    func testGlmThinkInstructionOutput() async throws {
        let model = "lmstudio-community/GLM-4.7-Flash-MLX-6bit"
        let provider = MLXProvider(baseURL: URL(string: serverURL)!)

        let req = ChatCompletionRequest(
            model: model,
            messages: [
                ChatMessage(role: "system", content: "You are a helpful assistant."),
                ChatMessage(role: "user", content: "Hello!")
            ],
            maxTokens: 200,
            includeReasoning: false
        )

        var content = ""
        for try await chunk in provider.stream(req) {
            if let c = chunk.deltaContent { content += c }
        }

        print("System prompt: \(systemPrompt)")
        print("Response (\(content.count) chars): \(content)")

        let hasThink = content.contains("<think>") || content.contains("</think>")
        let parsed = ThinkingContentExtractor.extract(from: content)

        print("hasThink: \(hasThink), parsed.hasThinking: \(parsed.hasThinking)")
        print("parsed.thinking (\(parsed.thinking.count)): \(parsed.thinking)")
        print("parsed.main (\(parsed.mainContent.count)): \(parsed.mainContent)")

        #expect(!content.isEmpty, "Model should respond")
    }
}
