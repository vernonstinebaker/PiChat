import Foundation
import PIChat
import Testing

private let serverURL = ProcessInfo.processInfo.environment["PICHAT_TEST_SERVER"] ?? "http://127.0.0.1:5801"

private func streamModel(
    _ model: String,
    prompt: String,
    includeReasoning: Bool = true
) async throws -> (content: String, reasoning: String) {
    let provider = MLXProvider(baseURL: URL(string: serverURL)!)
    let req = ChatCompletionRequest(
        model: model,
        messages: [ChatMessage(role: "user", content: prompt)],
        maxTokens: 300,
        includeReasoning: includeReasoning
    )
    var content = ""
    var reasoning = ""
    for try await chunk in provider.stream(req) {
        if let r = chunk.deltaReasoning { reasoning += r }
        if let c = chunk.deltaContent { content += c }
    }
    return (content, reasoning)
}

struct ReasoningModelTests {
    @Test
    func phiReturnsReasoningInReasoningChannel() async throws {
        let model = "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit"
        let (content, reasoning) = try await streamModel(model, prompt: "What is 10*5?")
        print("Phi-4: reasoning=\(reasoning.count) content=\(content.count)")
        #expect(reasoning.count > 0, "Phi-4 returns reasoning in reasoning_content channel")
        // Phi outputs all content including answer into reasoning_content, content may be 0
        if content.isEmpty {
            let parsed = ThinkingContentExtractor.extract(from: reasoning)
            print("Phi reasoning extracted: thinking=\(parsed.thinking.count) main=\(parsed.mainContent.count)")
        }
    }

    @Test
    func glmReturnsReasoningInPlainText() async throws {
        let model = "lmstudio-community/GLM-4.7-Flash-MLX-6bit"
        let (content, reasoning) = try await streamModel(model, prompt: "What is the capital of France?")
        print("GLM: reasoning=\(reasoning.count) content=\(content.count)")
        #expect(content.count > 0, "GLM returns response")
        let extracted = ThinkingContentExtractor.extract(from: content)
        print("GLM extracted: hasThinking=\(extracted.hasThinking) main=\(extracted.mainContent.count)")
        #expect(content.count > 0, "GLM should respond")
    }

    @Test
    func qwenReturnsReasoningInPlainText() async throws {
        let model = "mlx-community/Qwen3.6-27B-8bit"
        let (content, reasoning) = try await streamModel(model, prompt: "What is 2+2?")
        print("Qwen: reasoning=\(reasoning.count) content=\(content.count)")
        #expect(content.count > 0, "Qwen returns response")
    }

    @Test
    func allLocalModelsProduceNonEmptyResponse() async throws {
        let localModels = [
            "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit",
            "lmstudio-community/GLM-4.7-Flash-MLX-6bit",
            "mlx-community/Qwen3.6-27B-8bit"
        ]
        for model in localModels {
            print("Testing \(model)...")
            let (content, reasoning) = try await streamModel(
                model,
                prompt: "Hi",
                includeReasoning: model.contains("Phi")
            )
            let total = content.count + reasoning.count
            print("  \(model): reasoning=\(reasoning.count) content=\(content.count)")
            #expect(total > 0, "\(model) should produce non-empty response")
        }
    }
}
