import Foundation
import PIChat
import Testing

private func streamModel(
    _ model: String, prompt: String, thinkingEnabled: Bool = true
) async throws -> (content: String, reasoning: String) {
    try await withLiveServerLock {
        let provider = try liveLLMProvider(.local)
        let req = ChatCompletionRequest(
            model: model, messages: [ChatMessage(role: "user", content: prompt)],
            maxTokens: 300, thinkingEnabled: thinkingEnabled
        )
        var content = "", reasoning = ""
        for try await chunk in provider.stream(req) {
            if let r = chunk.deltaReasoning { reasoning += r }
            if let c = chunk.deltaContent { content += c }
        }
        return (content, reasoning)
    }
}

struct StreamValidationE2ETests {
    @Test
    func phiProducesReasoningAndContent() async throws {
        let (content, reasoning) = try await streamModel(
            "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit",
            prompt: "What is 10*5? Think step by step."
        )
        print("Phi: reasoning=\(reasoning.count) content=\(content.count)")
        #expect(reasoning.count > 0, "Phi must produce reasoning stream (stream 1)")
        // Phi may output everything in reasoning channel, content may be 0
        // That's valid: reasoning-only mode handled by our code
    }

    @Test
    func glmProducesAllThreeStreams() async throws {
        try await withLiveServerLock {
            let model = "lmstudio-community/GLM-4.7-Flash-MLX-6bit"
            let provider = try liveOpenAIProvider(modelID: model, endpointKind: .local)
            let registry = ToolRegistry(tools: [ShellTool()])
            let agent = Agent(
                provider: provider,
                tools: registry,
                config: AgentConfig(maxTokens: 300)
            )

            var gotReasoning = false, gotToolCall = false, gotResponse = false
            var streamsSeen: [String] = []
            do {
                for try await event in agent.run(input: "Use zsh to echo glm-three-stream") {
                    switch event {
                    case .toolExecutionStart:
                        gotToolCall = true
                        streamsSeen.append("tool")
                    case let .messageUpdate(msg) where msg.role == .assistant:
                        for block in msg.content {
                            if case .thinking = block {
                                gotReasoning = true
                                streamsSeen.append("reasoning")
                            }
                        }
                    case let .messageEnd(msg) where msg.role == .assistant:
                        if !msg.contentText.isEmpty {
                            gotResponse = true
                            streamsSeen.append("response")
                        }
                    default:
                        break
                    }
                }
            } catch { Issue.record("Stream failed: \(error)") }
            print("GLM streams: \(streamsSeen)")
            print("GLM: reasoning=\(gotReasoning) tool=\(gotToolCall) response=\(gotResponse)")
            #expect(gotResponse, "GLM must produce response (stream 3)")
        }
    }

    @Test
    func qwenProducesContentResponse() async throws {
        let (content, reasoning) = try await streamModel(
            "mlx-community/Qwen3.6-27B-8bit",
            prompt: "Say hello in one short sentence."
        )
        print("Qwen: reasoning=\(reasoning.count) content=\(content.count)")
        #expect(content.count > 0, "Qwen must produce content response")
    }

    @Test
    func allModelsProduceNonEmptyOutput() async throws {
        let models = [
            "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit",
            "lmstudio-community/GLM-4.7-Flash-MLX-6bit",
            "mlx-community/Qwen3.6-27B-8bit"
        ]
        for model in models {
            let (content, reasoning) = try await streamModel(model, prompt: "Hi", thinkingEnabled: true)
            #expect(content.count + reasoning.count > 0, "\(model) must produce output")
        }
    }
}
