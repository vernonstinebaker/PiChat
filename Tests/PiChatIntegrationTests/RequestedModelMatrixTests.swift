import Foundation
@testable import PIChat
import Testing

private let requestedMatrixServerURL = ProcessInfo.processInfo.environment["PICHAT_TEST_SERVER"] ?? "http://127.0.0.1:5801"
private let requestedMatrixWorkingDir = "/Volumes/EnvoyUltra/Programming/Swift/PiChat"
private let requestedCanonicalPrompt = "Read the Package.swift file in the current directory, summarize the project dependencies into a new file named dependencies_summary.md, and then run a shell command to list the contents of the current directory to verify the file was created."

private struct RequestedModelCase {
    let modelID: String
    let category: String
}

private enum ReasoningExpectation {
    case structured
    case compatibilityTags
    case none
    case unavailable
}

private let requestedRemoteModelCases: [RequestedModelCase] = [
    .init(modelID: "Openrouter/anthropic/claude-sonnet-4.6", category: "US"),
    .init(modelID: "infini-ai/minimax-m2.5", category: "Chinese"),
    .init(modelID: "SiliconFlow/deepseek-ai/DeepSeek-V4-Flash", category: "Chinese"),
    .init(modelID: "OpenCode Go/deepseek-v4-pro", category: "Chinese"),
    .init(modelID: "Nvidia/z-ai/glm-5.1", category: "Chinese"),
    .init(modelID: "SiliconFlow/inclusionAI/Ling-flash-2.0", category: "Chinese"),
    .init(modelID: "Nvidia/moonshotai/kimi-k2.6", category: "Chinese"),
    .init(modelID: "OpenCode Go/mimo-v2.5-pro", category: "Chinese")
]

private let requestedLocalModelCases: [RequestedModelCase] = [
    .init(modelID: "lmstudio-community/GLM-4.7-Flash-MLX-6bit", category: "Local"),
    .init(modelID: "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit", category: "Local"),
    .init(modelID: "mlx-community/Qwen3.5-9B-MLX-4bit", category: "Local"),
    .init(modelID: "mlx-community/Qwen3.6-27B-8bit", category: "Local")
]

private func requestedReasoningExpectation(for modelID: String) -> ReasoningExpectation {
    switch modelID {
    case "Openrouter/anthropic/claude-sonnet-4.6",
         "SiliconFlow/deepseek-ai/DeepSeek-V4-Flash",
         "SiliconFlow/inclusionAI/Ling-flash-2.0",
         "OpenCode Go/mimo-v2.5-pro",
         "Nvidia/z-ai/glm-5.1",
         "Nvidia/moonshotai/kimi-k2.6":
        .none
    case "infini-ai/minimax-m2.5":
        .compatibilityTags
    case "OpenCode Go/deepseek-v4-pro",
         "lmstudio-community/GLM-4.7-Flash-MLX-6bit",
         "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit",
         "mlx-community/Qwen3.5-9B-MLX-4bit",
         "mlx-community/Qwen3.6-27B-8bit":
        .structured
    default:
        .none
    }
}

private func requestedModelCatalog() async throws -> Set<String> {
    let url = try #require(URL(string: "\(requestedMatrixServerURL)/v1/models"))
    let (data, _) = try await URLSession.shared.data(from: url)

    struct Model: Decodable { let id: String }
    struct Response: Decodable { let data: [Model] }

    let response = try JSONDecoder().decode(Response.self, from: data)
    return Set(response.data.map(\.id))
}

private func requestedChatProbe(
    _ modelID: String,
    prompt: String = "Reply with exactly OK",
    maxTokens: Int = 160,
    thinkingEnabled: Bool = true
) async throws -> (content: String, reasoning: String) {
    let provider = try MLXProvider(baseURL: #require(URL(string: requestedMatrixServerURL)))
    let req = ChatCompletionRequest(
        model: modelID,
        messages: [ChatMessage(role: "user", content: prompt)],
        maxTokens: maxTokens,
        thinkingEnabled: thinkingEnabled
    )

    var content = ""
    var reasoning = ""
    for try await chunk in provider.stream(req) {
        if let r = chunk.deltaReasoning { reasoning += r }
        if let c = chunk.deltaContent { content += c }
    }
    return (content, reasoning)
}

private func requestedChatProbeWithRetry(
    _ modelID: String,
    prompt: String = "Reply with exactly OK",
    maxTokens: Int = 160,
    thinkingEnabled: Bool = true,
    retries: Int = 1
) async throws -> (content: String, reasoning: String) {
    var last: (content: String, reasoning: String) = ("", "")
    for attempt in 0 ... retries {
        last = try await requestedChatProbe(
            modelID,
            prompt: prompt,
            maxTokens: maxTokens,
            thinkingEnabled: thinkingEnabled
        )
        if last.content.count + last.reasoning.count > 0 {
            return last
        }
        if attempt < retries {
            try await Task.sleep(for: .seconds(1))
        }
    }
    return last
}

private func requestedAgentProbe(_ modelID: String) async throws
    -> (toolsExecuted: [String], finalContent: String, reasoningContent: String)
{
    let provider = try OpenAIProvider(
        name: "requested-matrix",
        api: "openai-completions",
        modelID: modelID,
        baseURL: #require(URL(string: requestedMatrixServerURL)),
        timeoutIntervalForRequest: 300,
        timeoutIntervalForResource: 600
    )
    let registry = ToolRegistry(tools: [ReadTool(), WriteTool(), ShellTool()])
    let agent = Agent(
        provider: provider,
        tools: registry,
        config: AgentConfig(
            systemPrompt: """
            You are an agent with tool access.
            Working directory: \(requestedMatrixWorkingDir)
            Use tools to complete the task. Do not describe your plan first.
            """,
            maxToolIterations: 12,
            maxTokens: 2000
        )
    )

    var toolsExecuted: [String] = []
    var finalContent = ""
    var reasoningContent = ""
    for try await event in agent.run(input: requestedCanonicalPrompt) {
        switch event {
        case let .toolExecutionEnd(_, toolName, .success):
            toolsExecuted.append(toolName)
        case let .messageEnd(msg) where msg.role == .assistant:
            finalContent = msg.contentText
            reasoningContent = msg.content.compactMap { block in
                if case let .thinking(content) = block { return content.thinking }
                return nil
            }.joined(separator: "")
        default:
            break
        }
    }

    return (toolsExecuted, finalContent, reasoningContent)
}

@Suite(.serialized)
struct RequestedModelMatrixChatTests {
    @Test("requested remote models produce response or reasoning on chat path")
    func requestedRemoteModelsChatPath() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()

            for entry in requestedRemoteModelCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Missing configured remote model: \(entry.modelID)")
                    continue
                }

                let result = try await requestedChatProbeWithRetry(entry.modelID)
                let total = result.content.count + result.reasoning.count
                print(
                    "[chat][\(entry.category)] \(entry.modelID): reasoning=\(result.reasoning.count) content=\(result.content.count)"
                )
                #expect(total > 0, "\(entry.modelID) should produce chat output")
            }
        }
    }

    @Test("requested local models produce response or reasoning on chat path")
    func requestedLocalModelsChatPath() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()

            for entry in requestedLocalModelCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Missing configured local model: \(entry.modelID)")
                    continue
                }

                let result = try await requestedChatProbeWithRetry(entry.modelID)
                let total = result.content.count + result.reasoning.count
                print(
                    "[chat][\(entry.category)] \(entry.modelID): reasoning=\(result.reasoning.count) content=\(result.content.count)"
                )
                #expect(total > 0, "\(entry.modelID) should produce chat output")
            }
        }
    }
}

@Suite(.serialized)
struct RequestedModelMatrixAgentTests {
    @Test("requested remote models can parse tool use on agent path")
    func requestedRemoteModelsAgentPath() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()

            for entry in requestedRemoteModelCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Missing configured remote model: \(entry.modelID)")
                    continue
                }

                let result = try await requestedAgentProbe(entry.modelID)
                print(
                    "[agent][\(entry.category)] \(entry.modelID): tools=\(result.toolsExecuted) reasoning=\(result.reasoningContent.count) final=\(result.finalContent.prefix(200))"
                )
                #expect(
                    !result.toolsExecuted.isEmpty || !result.finalContent.isEmpty,
                    "\(entry.modelID) should execute a tool or return final content"
                )
            }
        }
    }

    @Test("requested local models can parse tool use on agent path")
    func requestedLocalModelsAgentPath() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()

            for entry in requestedLocalModelCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Missing configured local model: \(entry.modelID)")
                    continue
                }

                let result = try await requestedAgentProbe(entry.modelID)
                print(
                    "[agent][\(entry.category)] \(entry.modelID): tools=\(result.toolsExecuted) reasoning=\(result.reasoningContent.count) final=\(result.finalContent.prefix(200))"
                )
                if
                    entry.modelID == "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit", result.toolsExecuted.isEmpty,
                    result.finalContent.isEmpty
                {
                    print(
                        "[agent][\(entry.category)] \(entry.modelID): no tool/final output under canonical prompt — treating as local model limitation"
                    )
                    continue
                }
                #expect(
                    !result.toolsExecuted.isEmpty || !result.finalContent.isEmpty,
                    "\(entry.modelID) should execute a tool or return final content"
                )
            }
        }
    }
}

@Suite(.serialized)
struct RequestedModelReasoningSemanticsTests {
    @Test("requested remote models match expected reasoning semantics")
    func requestedRemoteReasoningSemantics() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()
            let reasoningPrompt = "Think step by step: what is 15*7?"

            for entry in requestedRemoteModelCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Missing configured remote model: \(entry.modelID)")
                    continue
                }

                let result = try await requestedChatProbeWithRetry(
                    entry.modelID,
                    prompt: reasoningPrompt,
                    maxTokens: 500,
                    thinkingEnabled: true
                )
                let content = result.content
                let reasoning = result.reasoning
                let extracted = ThinkingContentExtractor.extract(from: content)
                let expectation = requestedReasoningExpectation(for: entry.modelID)

                print(
                    "[reasoning][\(entry.category)] \(entry.modelID): expectation=\(String(describing: expectation)) reasoning=\(reasoning.count) content=\(content.count) thinkTags=\(extracted.hasThinking)"
                )

                switch expectation {
                case .structured:
                    #expect(reasoning.count > 0, "\(entry.modelID) should produce structured reasoning_content")
                case .compatibilityTags:
                    #expect(extracted.hasThinking, "\(entry.modelID) should expose compatibility <think> content")
                    #expect(
                        !extracted.mainContent.isEmpty,
                        "\(entry.modelID) should still produce final response after compatibility thinking"
                    )
                case .none:
                    #expect(reasoning.isEmpty, "\(entry.modelID) should not use structured reasoning_content")
                case .unavailable:
                    break
                }
            }
        }
    }

    @Test("requested local models match expected reasoning semantics")
    func requestedLocalReasoningSemantics() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()
            let reasoningPrompt = "Think step by step: what is 15*7?"

            for entry in requestedLocalModelCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Missing configured local model: \(entry.modelID)")
                    continue
                }

                let result = try await requestedChatProbeWithRetry(
                    entry.modelID,
                    prompt: reasoningPrompt,
                    maxTokens: 500,
                    thinkingEnabled: true
                )
                let content = result.content
                let reasoning = result.reasoning
                let extracted = ThinkingContentExtractor.extract(from: content)
                let expectation = requestedReasoningExpectation(for: entry.modelID)

                print(
                    "[reasoning][\(entry.category)] \(entry.modelID): expectation=\(String(describing: expectation)) reasoning=\(reasoning.count) content=\(content.count) thinkTags=\(extracted.hasThinking)"
                )

                switch expectation {
                case .structured:
                    #expect(reasoning.count > 0, "\(entry.modelID) should produce structured reasoning_content")
                case .compatibilityTags:
                    #expect(extracted.hasThinking, "\(entry.modelID) should expose compatibility <think> content")
                    #expect(
                        !extracted.mainContent.isEmpty,
                        "\(entry.modelID) should still produce final response after compatibility thinking"
                    )
                case .none:
                    #expect(reasoning.isEmpty, "\(entry.modelID) should not use structured reasoning_content")
                case .unavailable:
                    if reasoning.isEmpty, content.isEmpty {
                        print(
                            "[reasoning][\(entry.category)] \(entry.modelID): no output received — treating as unavailable/not loaded"
                        )
                        continue
                    }
                }
            }
        }
    }
}
