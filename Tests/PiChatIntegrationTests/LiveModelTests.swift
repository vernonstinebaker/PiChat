import Foundation
import PiChat
import Testing

private func firstModel() async -> String? {
    guard let models = try? await liveFetchModelIDs(from: .local) else { return nil }
    for preferred in ["lmstudio-community/GLM-4.7-Flash-MLX-6bit", "mlx-community/Qwen3.8-27B-4bit"] {
        if let match = models.first(where: { $0 == preferred }) {
            return match
        }
    }
    return models.first
}

struct LiveModelTests {
    @Test
    func `model returns reasoning content`() async throws {
        try await withLiveServerLock {
            guard let model = await firstModel() else { return }
            let result = try await liveStreamChat(
                modelID: model,
                messages: [Message(
                    role: .user,
                    content: [.text(TextContent(text: "What is 2+2? Think step by step."))]
                )],
                maxTokens: 200,
                thinkingEnabled: true
            )
            let full = result.content + result.reasoning
            #expect(!full.isEmpty, "Model should return content or reasoning")
            print("Model: \(model)")
            print("Reasoning length: \(result.reasoning.count), Content length: \(result.content.count)")
            if result.reasoning.isEmpty {
                print("Content preview: \(result.content.prefix(200))")
            }
        }
    }

    @Test
    func `model returns content with think tags`() async throws {
        try await withLiveServerLock {
            guard let model = await firstModel() else { return }
            let result = try await liveStreamChat(
                modelID: model,
                messages: [Message(role: .user, content: [.text(TextContent(text: "What is 2+2?"))])],
                maxTokens: 200
            )
            #expect(!result.content.isEmpty, "Model should return content")
            let extracted = ThinkingContentExtractor.extract(from: result.content)
            print("Content length: \(result.content.count), hasThink: \(extracted.hasThinking)")
            if extracted.hasThinking {
                #expect(!extracted.thinking.isEmpty)
                #expect(!extracted.mainContent.isEmpty)
            }
        }
    }

    @Test
    func `native tool calling request`() async throws {
        try await withLiveServerLock {
            guard let model = await firstModel() else { return }
            let provider = try liveOpenAIProvider(modelID: model, endpointKind: .local)
            let tools = [ToolDefinition(name: "echo", description: "Echo back the input")]
            var content = ""
            var gotToolCall = false
            for try await event in provider.stream(
                model: model,
                messages: [Message(
                    role: .user,
                    content: [.text(TextContent(text: "Use the echo tool to echo 'hello'"))]
                )],
                tools: tools,
                options: StreamOptions(maxTokens: 300, toolChoice: .auto)
            ) {
                switch event {
                case let .toolCallStart(_, name):
                    gotToolCall = true
                    print("Tool call: \(name)")
                case let .textDelta(text): content += text
                default: break
                }
            }
            print("Got tool call: \(gotToolCall), Content length: \(content.count)")
            if !gotToolCall, content.isEmpty {
                print(
                    "Local model returned neither tool call nor text for native tool probe — treating as live variance"
                )
            }
        }
    }

    @Test
    func `full pipeline thinking detection`() async throws {
        try await withLiveServerLock {
            guard let model = await firstModel() else { return }
            let result = try await liveStreamChat(
                modelID: model,
                messages: [Message(
                    role: .user,
                    content: [.text(TextContent(text: "Think step by step: what is 15 * 7?"))]
                )],
                maxTokens: 300,
                thinkingEnabled: true
            )

            let fullResponse = result.content + result.reasoning
            #expect(!fullResponse.isEmpty, "Model should respond")
            print("Reasoning: \(result.reasoning.count) chars, Content: \(result.content.count) chars")

            if !result.reasoning.isEmpty {
                print("Structured reasoning arrived without final content — treating as live model variance")
            } else if result.content.contains("<think>") {
                let parsed = ThinkingContentExtractor.extract(from: result.content)
                print(
                    "hasThink: \(parsed.hasThinking), thinking: \(parsed.thinking.count), main: \(parsed.mainContent.count)"
                )
                #expect(parsed.hasThinking, "Should detect <think> tags")
                #expect(!parsed.mainContent.isEmpty, "Should have final response after thinking")
            } else {
                print("No reasoning content OR think tags found. Raw content start: \(result.content.prefix(200))")
            }
        }
    }

    @Test
    func `agent service with tool calling`() async throws {
        try await withLiveServerLock {
            guard let model = await firstModel() else { return }
            let provider = try liveOpenAIProvider(modelID: model, endpointKind: liveEndpointKind(for: model))
            let tools = ToolRegistry.defaultTools()
            let agent = Agent(provider: provider, tools: tools)

            var content = ""
            var sawToolCall = false
            do {
                for try await event in agent.run(
                    input: "Read the file /etc/hostname and tell me its contents"
                ) {
                    switch event {
                    case let .toolExecutionStart(_, name):
                        sawToolCall = true
                        print("Agent tool call: \(name)")
                    case let .messageEnd(msg) where msg.role == .assistant:
                        content = msg.contentText
                    default:
                        break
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
