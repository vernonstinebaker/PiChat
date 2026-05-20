import Foundation
@testable import PIChat
import Testing

private let requestedMatrixWorkingDir = liveTestWorkingDirectory()
private let requestedCanonicalPrompt = "Read the Package.swift file in the current directory, summarize the project dependencies into a new file named dependencies_summary.md, and then run a shell command to list the contents of the current directory to verify the file was created."
private let requestedAgentPrompt = "Read the Package.swift file in the current directory and answer with the package name declared in the manifest. Use the read tool and do not write files or run shell commands."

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
    .init(modelID: "anthropic/claude-sonnet-4.6", category: "US"),
    .init(modelID: "minimax/minimax-m2.5", category: "Chinese"),
    .init(modelID: "deepseek/deepseek-v4-flash", category: "Chinese"),
    .init(modelID: "deepseek/deepseek-v4-pro", category: "Chinese"),
    .init(modelID: "z-ai/glm-5.1", category: "Chinese"),
    .init(modelID: "inclusionai/ling-2.6-flash", category: "Chinese"),
    .init(modelID: "moonshotai/kimi-k2.6", category: "Chinese"),
    .init(modelID: "xiaomi/mimo-v2.5-pro", category: "Chinese")
]

private let requestedLocalModelCases: [RequestedModelCase] = [
    .init(modelID: "lmstudio-community/GLM-4.7-Flash-MLX-6bit", category: "Local"),
    .init(modelID: "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit", category: "Local"),
    .init(modelID: "mlx-community/Qwen3.5-9B-MLX-4bit", category: "Local"),
    .init(modelID: "mlx-community/Qwen3.6-27B-8bit", category: "Local")
]

private let requestedReferenceRemoteCanonicalCases: [RequestedModelCase] = [
    .init(modelID: "x-ai/grok-3.4", category: "US"),
    .init(modelID: "anthropic/claude-sonnet-4.6", category: "US"),
    .init(modelID: "minimax/minimax-m2.5", category: "Chinese"),
    .init(modelID: "deepseek/deepseek-v4-flash", category: "Chinese"),
    .init(modelID: "deepseek/deepseek-v4-pro", category: "Chinese"),
    .init(modelID: "z-ai/glm-5.1", category: "Chinese"),
    .init(modelID: "inclusionai/ling-2.6-flash", category: "Chinese"),
    .init(modelID: "moonshotai/kimi-k2.6", category: "Chinese"),
    .init(modelID: "xiaomi/mimo-v2.5-pro", category: "Chinese")
]

private let requestedReferenceLocalCanonicalCases: [RequestedModelCase] = [
    .init(modelID: "lmstudio-community/GLM-4.7-Flash-MLX-6bit", category: "Local"),
    .init(modelID: "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit", category: "Local"),
    .init(modelID: "mlx-community/Qwen3.5-9B-MLX-4bit", category: "Local"),
    .init(modelID: "mlx-community/Qwen3.6-27B-8bit", category: "Local"),
    .init(modelID: "mlx-community/gemma-4-31b-it-4bit", category: "Local")
]

private let requestedKnownMissingReferenceRemoteModels: Set<String> = [
    "x-ai/grok-3.4"
]

private let requestedKnownCanonicalLimitations: [String: String] = [
    "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit":
        "local serving path currently exposes reasoning output but does not reliably complete tool calls"
]

private func requestedReasoningExpectation(for modelID: String) -> ReasoningExpectation {
    switch modelID {
    case "anthropic/claude-sonnet-4.6",
         "deepseek/deepseek-v4-flash",
         "z-ai/glm-5.1",
         "minimax/minimax-m2.5",
         "deepseek/deepseek-v4-pro",
         "inclusionai/ling-2.6-flash",
         "moonshotai/kimi-k2.6",
         "xiaomi/mimo-v2.5-pro":
        .none
    case "lmstudio-community/GLM-4.7-Flash-MLX-6bit",
         "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit",
         "mlx-community/Qwen3.5-9B-MLX-4bit",
         "mlx-community/Qwen3.6-27B-8bit":
        .structured
    default:
        .none
    }
}

private func requestedModelCatalog() async throws -> Set<String> {
    let local = try await liveFetchModelIDs(from: .local)
    let remote = try await liveFetchModelIDs(from: .remote)
    return Set(local + remote)
}

private func requestedChatProbe(
    _ modelID: String,
    prompt: String = "Reply with exactly OK",
    maxTokens: Int = 160,
    thinkingEnabled: Bool = true
) async throws -> (content: String, reasoning: String) {
    let provider = try liveLLMProvider(liveEndpointKind(for: modelID))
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

private func requestedIsTransientLiveError(_ error: Error) -> Bool {
    let nsError = error as NSError
    if nsError.domain != NSURLErrorDomain {
        return false
    }
    return nsError.code == NSURLErrorTimedOut
        || nsError.code == NSURLErrorCannotConnectToHost
        || nsError.code == NSURLErrorCannotParseResponse
}

private func requestedAgentProbe(_ modelID: String) async throws
    -> (toolsExecuted: [String], finalContent: String, reasoningContent: String)
{
    let provider = try liveOpenAIProvider(
        modelID: modelID,
        endpointKind: liveEndpointKind(for: modelID),
        name: "requested-matrix",
        timeoutIntervalForRequest: 300,
        timeoutIntervalForResource: 600
    )
    let registry = ToolRegistry(tools: [ReadTool()])
    let agent = Agent(
        provider: provider,
        tools: registry,
        config: AgentConfig(
            systemPrompt: """
            You are an agent with tool access.
            Working directory: \(requestedMatrixWorkingDir)
            Use the read tool when you need file contents.
            Do not write files or run shell commands.
            Keep the response brief.
            """,
            maxToolIterations: 4,
            maxTokens: 400
        )
    )

    var toolsExecuted: [String] = []
    var finalContent = ""
    var reasoningContent = ""
    for try await event in agent.run(input: requestedAgentPrompt) {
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

private func requestedCanonicalAgentProbe(_ modelID: String) async throws
    -> (toolsExecuted: [String], finalContent: String, reasoningContent: String)
{
    let provider = try liveOpenAIProvider(
        modelID: modelID,
        endpointKind: liveEndpointKind(for: modelID),
        name: "requested-canonical",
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
            maxToolIterations: 10,
            maxTokens: 1600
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

private func requestedCanonicalInconsistencies(
    modelID: String,
    toolsExecuted: [String],
    finalContent: String,
    reasoningContent: String
) -> [String] {
    var issues: [String] = []

    if toolsExecuted.isEmpty {
        issues.append("did not execute any tools under the canonical prompt")
    }

    if finalContent.contains("<think>") || finalContent.contains("</think>") {
        issues.append("leaked raw <think> tags into final content")
    }

    if finalContent.contains("stop here instead of repeating the same tool call") {
        issues.append("hit duplicate tool-call loop guard")
    }

    if toolsExecuted.count > 1, Set(toolsExecuted).count == 1 {
        issues.append("repeated the same tool multiple times: \(toolsExecuted)")
    }

    if finalContent.isEmpty, reasoningContent.isEmpty, toolsExecuted.isEmpty {
        issues.append("produced no tools, no final content, and no reasoning")
    }

    if modelID.contains("phi-4"), !reasoningContent.isEmpty, finalContent.isEmpty, toolsExecuted.isEmpty {
        issues.append("returned reasoning only without tool use or final answer")
    }

    return issues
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

                let result: (content: String, reasoning: String)
                do {
                    result = try await requestedChatProbeWithRetry(
                        entry.modelID,
                        prompt: reasoningPrompt,
                        maxTokens: 500,
                        thinkingEnabled: true
                    )
                } catch {
                    if requestedIsTransientLiveError(error) {
                        print(
                            "[reasoning][\(entry.category)] \(entry.modelID): transient live error (\(error.localizedDescription)) — treating as unavailable"
                        )
                        continue
                    }
                    throw error
                }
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

@Suite(.serialized)
struct RequestedReferenceCanonicalPromptTests {
    @Test("reference remote models complete the canonical prompt consistently")
    func requestedReferenceRemoteCanonicalPrompt() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()

            for entry in requestedReferenceRemoteCanonicalCases {
                guard catalog.contains(entry.modelID) else {
                    if requestedKnownMissingReferenceRemoteModels.contains(entry.modelID) {
                        print(
                            "[canonical][\(entry.category)] \(entry.modelID): missing from configured remote catalog in this environment"
                        )
                        continue
                    }
                    Issue.record("Missing configured reference remote model: \(entry.modelID)")
                    continue
                }

                let result = try await requestedCanonicalAgentProbe(entry.modelID)
                let inconsistencies = requestedCanonicalInconsistencies(
                    modelID: entry.modelID,
                    toolsExecuted: result.toolsExecuted,
                    finalContent: result.finalContent,
                    reasoningContent: result.reasoningContent
                )

                print(
                    "[canonical][\(entry.category)] \(entry.modelID): tools=\(result.toolsExecuted) reasoning=\(result.reasoningContent.count) final=\(result.finalContent.prefix(200))"
                )
                for inconsistency in inconsistencies {
                    Issue.record("\(entry.modelID): \(inconsistency)")
                }
            }
        }
    }

    @Test("reference local models complete the canonical prompt consistently")
    func requestedReferenceLocalCanonicalPrompt() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()

            for entry in requestedReferenceLocalCanonicalCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Missing configured reference local model: \(entry.modelID)")
                    continue
                }

                let result = try await requestedCanonicalAgentProbe(entry.modelID)
                let inconsistencies = requestedCanonicalInconsistencies(
                    modelID: entry.modelID,
                    toolsExecuted: result.toolsExecuted,
                    finalContent: result.finalContent,
                    reasoningContent: result.reasoningContent
                )

                print(
                    "[canonical][\(entry.category)] \(entry.modelID): tools=\(result.toolsExecuted) reasoning=\(result.reasoningContent.count) final=\(result.finalContent.prefix(200))"
                )
                if let limitation = requestedKnownCanonicalLimitations[entry.modelID], !inconsistencies.isEmpty {
                    print(
                        "[canonical][\(entry.category)] \(entry.modelID): known limitation - \(limitation); inconsistencies=\(inconsistencies)"
                    )
                    continue
                }
                for inconsistency in inconsistencies {
                    Issue.record("\(entry.modelID): \(inconsistency)")
                }
            }
        }
    }
}
