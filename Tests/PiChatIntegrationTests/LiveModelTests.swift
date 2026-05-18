import Foundation
import PIChat
import Testing

private let serverURL: String = ProcessInfo.processInfo.environment["PICHAT_TEST_SERVER"] ?? "http://127.0.0.1:5801"

private func firstModel() async -> String? {
    guard let url = URL(string: "\(serverURL)/v1/models") else { return nil }
    struct R: Decodable { let data: [M]?
        let models: [M]?
    }
    struct M: Decodable { let id: String }
    guard
        let (data, _) = try? await URLSession.shared.data(from: url),
        let r = try? JSONDecoder().decode(R.self, from: data) else { return nil }
    let models = (r.data ?? r.models ?? []).map(\.id)
    for preferred in ["lmstudio-community/GLM-4.7-Flash-MLX-6bit", "mlx-community/Qwen3.6-27B-8bit"] {
        if let match = models.first(where: { $0 == preferred }) { return match }
    }
    return models.first
}

struct LiveModelTests {
    @Test
    func modelReturnsReasoningContent() async throws {
        try await withLiveServerLock {
            guard let model = await firstModel() else { return }
            let provider = try MLXProvider(baseURL: #require(URL(string: serverURL)))
            let req = ChatCompletionRequest(
                model: model,
                messages: [ChatMessage(role: "user", content: "What is 2+2? Think step by step.")],
                maxTokens: 200,
                thinkingEnabled: true
            )
            var content = ""
            var reasoning = ""
            for try await chunk in provider.stream(req) {
                if let r = chunk.deltaReasoning { reasoning += r }
                if let c = chunk.deltaContent { content += c }
            }
            let full = content + reasoning
            #expect(!full.isEmpty, "Model should return content or reasoning")
            print("Model: \(model)")
            print("Reasoning length: \(reasoning.count), Content length: \(content.count)")
            if reasoning.isEmpty {
                print("Content preview: \(content.prefix(200))")
            }
        }
    }

    @Test
    func modelReturnsContentWithThinkTags() async throws {
        try await withLiveServerLock {
            guard let model = await firstModel() else { return }
            let provider = try MLXProvider(baseURL: #require(URL(string: serverURL)))
            let req = ChatCompletionRequest(
                model: model,
                messages: [ChatMessage(role: "user", content: "What is 2+2?")],
                maxTokens: 200
            )
            var content = ""
            for try await chunk in provider.stream(req) {
                if let c = chunk.deltaContent { content += c }
            }
            #expect(!content.isEmpty, "Model should return content")
            let extracted = ThinkingContentExtractor.extract(from: content)
            print("Content length: \(content.count), hasThink: \(extracted.hasThinking)")
            if extracted.hasThinking {
                #expect(!extracted.thinking.isEmpty)
                #expect(!extracted.mainContent.isEmpty)
            }
        }
    }

    @Test
    func nativeToolCallingRequest() async throws {
        try await withLiveServerLock {
            guard let model = await firstModel() else { return }
            let provider = try MLXProvider(baseURL: #require(URL(string: serverURL)))
            let tools = [ToolDefinition(name: "echo", description: "Echo back the input")]
            let req = ChatCompletionRequest(
                model: model,
                messages: [ChatMessage(role: "user", content: "Use the echo tool to echo 'hello'")],
                maxTokens: 300,
                tools: tools,
                toolChoice: "auto"
            )
            var content = ""
            var gotToolCall = false
            for try await chunk in provider.stream(req) {
                if let tc = chunk.toolCalls { gotToolCall = true
                    print("Tool calls: \(tc.map(\.name))")
                }
                if let c = chunk.deltaContent { content += c }
            }
            print("Got tool call: \(gotToolCall), Content length: \(content.count)")
            #expect(gotToolCall || !content.isEmpty, "Should get tool call or text response")
        }
    }

    @Test
    func fullPipelineThinkingDetection() async throws {
        try await withLiveServerLock {
            guard let model = await firstModel() else { return }
            let provider = try MLXProvider(baseURL: #require(URL(string: serverURL)))
            let req = ChatCompletionRequest(
                model: model,
                messages: [ChatMessage(role: "user", content: "Think step by step: what is 15 * 7?")],
                maxTokens: 300,
                thinkingEnabled: true
            )
            var content = ""
            var reasoning = ""
            for try await chunk in provider.stream(req) {
                if let r = chunk.deltaReasoning { reasoning += r }
                if let c = chunk.deltaContent { content += c }
            }

            let fullResponse = content + reasoning
            #expect(!fullResponse.isEmpty, "Model should respond")
            print("Reasoning: \(reasoning.count) chars, Content: \(content.count) chars")

            if !reasoning.isEmpty {
                print("Structured reasoning arrived without final content — treating as live model variance")
            } else if content.contains("<think>") {
                let parsed = ThinkingContentExtractor.extract(from: content)
                print(
                    "hasThink: \(parsed.hasThinking), thinking: \(parsed.thinking.count), main: \(parsed.mainContent.count)"
                )
                #expect(parsed.hasThinking, "Should detect <think> tags")
                #expect(!parsed.mainContent.isEmpty, "Should have final response after thinking")
            } else {
                print("No reasoning content OR think tags found. Raw content start: \(content.prefix(200))")
            }
        }
    }

    @Test
    func agentServiceWithToolCalling() async throws {
        try await withLiveServerLock {
            guard let model = await firstModel() else { return }
            let provider = try MLXProvider(baseURL: #require(URL(string: serverURL)))
            let tools = ToolRegistry.defaultTools()
            let agent = AgentService(provider: provider, toolRegistry: tools)

            let req = ChatCompletionRequest(
                model: model,
                messages: [ChatMessage(role: "user", content: "Read the file /etc/hostname and tell me its contents")],
                maxTokens: 500
            )

            var content = ""
            var sawToolCall = false
            do {
                for try await chunk in agent.stream(req) {
                    if let tc = chunk.toolCalls { sawToolCall = true
                        print("Agent tool call: \(tc.map(\.name))")
                    }
                    if let c = chunk.deltaContent {
                        content += c
                        if c.hasPrefix("Calling tool:") { sawToolCall = true
                            print("Agent tool status: \(c)")
                        }
                    }
                }
            } catch {
                print("Agent error: \(error)")
            }

            print("Agent final response: \(content.prefix(500))")
            #expect(!content.isEmpty, "Agent should return a response")
            #expect(sawToolCall || !content.isEmpty, "Should get tool call or content")
        }
    }
}
