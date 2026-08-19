import Foundation
@testable import PiChat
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
}

// MARK: — Catalog model list (remote models accessed via local 5801 proxy)

// One entry per model in AGENTS.md. Use the full provider-prefixed ID exactly as
// the server advertises it. All route to .local (the vdsmini proxy server).

/// Latest verified catalog models.  When a newer version becomes available
/// (e.g. MiniMax M3, Grok 4.3, Claude Opus 4.8), prefer it over older variants.
/// Providers shift; the IDs below are what the local 5801 proxy advertises today.
/// Local alternatives: `Nvidia/minimaxai/minimax-m3`, `Openrouter/minimax/minimax-m3`,
/// `OpenCode Go/minimax-m3`, `Openrouter/x-ai/grok-4.3`.  We keep multiple providers to surface provider
/// drift (e.g. reasoning_content format differences between routes).
private let requestedCatalogModelCases: [RequestedModelCase] = [
    // US
    .init(modelID: "Openrouter/x-ai/grok-4.3", category: "US"),
    .init(modelID: "Openrouter/x-ai/grok-4.20", category: "US"),
    .init(modelID: "Openrouter/anthropic/claude-sonnet-4.6", category: "US"),
    // Chinese
    .init(modelID: "OpenCode Go/minimax-m3", category: "Chinese"),
    .init(modelID: "Openrouter/minimax/minimax-m3", category: "Chinese"),
    .init(modelID: "Nvidia/minimaxai/minimax-m3", category: "Chinese"),
    .init(modelID: "Openrouter/deepseek/deepseek-v4-flash", category: "Chinese"),
    .init(modelID: "OpenCode Go/deepseek-v4-pro", category: "Chinese"),
    .init(modelID: "z.AI/glm-5.1", category: "Chinese"),
    .init(modelID: "Openrouter/moonshotai/kimi-k2.6", category: "Chinese"),
    .init(modelID: "Xiaomi MiMo/mimo-v2.5-pro", category: "Chinese"),
    // NVIDIA
    .init(modelID: "Openrouter/nvidia/nemotron-3-ultra-550b-a55b", category: "NVIDIA")
]

// MARK: — Local model prefixes (all MLX / lmstudio / prism models on the local machine)

private let requestedLocalModelPrefixes: [String] = [
    "AtomicChat/",
    "lmstudio-community/",
    "mlx-community/",
    "prism-ml/"
]

/// om0* voice models are out of scope for agent testing.
private let requestedLocalModelExclusions: [String] = [
    "mlx-community/om0",
    "mlx-community/om_",
    "mlx-community/om-"
]

/// Fetch all local models dynamically from the server at test time.
private func requestedFetchLocalModelCases() async throws -> [RequestedModelCase] {
    let ids = try await liveFetchModelIDs(from: .local)
    return ids
        .filter { id in requestedLocalModelPrefixes.contains { id.hasPrefix($0) } }
        .filter { id in !requestedLocalModelExclusions.contains { id.hasPrefix($0) } }
        .sorted()
        .map { RequestedModelCase(modelID: $0, category: "Local") }
}

// MARK: — Known limitations for canonical prompt tests

private let requestedKnownCanonicalLimitations: [String: String] = [
    "mlx-community/gemma-4-12B-it-8bit":
        "executes tool calls but loops on the identical read instead of progressing to write/shell",
    "mlx-community/gemma-4-31b-it-4bit":
        "executes read and shell but does not reliably complete the write step or produce a final answer",
    "mlx-community/Muse-Glimmer-30B-4bit":
        "tool-prompt responses are unstable server-side — intermittently empty streams or truncated atem markup",
    "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit":
        "local serving path currently exposes reasoning output but does not reliably complete tool calls",
    "lmstudio-community/Phi-4-reasoning-plus-MLX-4bit":
        "local serving path currently exposes reasoning output but does not reliably complete tool calls",
    "prism-ml/Ternary-Bonsai-8B-mlx-2bit":
        "small model completes read and write steps but does not reliably call shell or produce a final text response"
]

/// Local models whose live reasoning_content behaviour diverges from what
/// ModelFormatConfig.detect claims for the family. Recorded, not failed —
/// these track current serving-path reality, not PiChat bugs.
private let requestedKnownReasoningLimitations: [String: String] = [
    "lmstudio-community/GLM-4.7-Flash-MLX-6bit":
        "reasoning channel is prompt-dependent; simple probes frequently answer without reasoning_content",
    "mlx-community/Muse-Glimmer-30B-4bit":
        "reasoning channel is prompt-dependent; light prompts answer without reasoning_content",
    "lmstudio-community/NVIDIA-Nemotron-3-Nano-30B-A3B-MLX-4bit":
        "local route emits content only; no reasoning_content channel",
    "mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit":
        "local route emits content only; no reasoning_content channel",
    "mlx-community/Qwen3.6-27B-4bit":
        "local route emits content only; no reasoning_content channel",
    "mlx-community/Qwen3.8-27B-4bit":
        "local route emits no reasoning_content; reasoning arrives as inline <think> tags or plain content"
]

private let requestedKnownLocalOutputLimitations: [String: String] = [
    "mlx-community/Muse-Glimmer-30B-4bit":
        "tool-prompt responses are unstable server-side — intermittently empty streams or truncated atem markup",
    "mlx-community/diffusiongemma-26B-A4B-it-4bit":
        "local serving path advertises the model but can complete streams without output",
    "mlx-community/gemma-4-12B-it-8bit":
        "local catalog marks this Gemma4 unified model unsupported by the current loader",
    "mlx-community/gemma-4-12B-it-bf16":
        "local catalog marks this Gemma4 unified model unsupported by the current loader"
]

/// Catalog models with known server-side or persistent limitations on the canonical prompt.
/// These are skipped from hard failure — the issue is logged but not recorded as a test issue.
private let requestedKnownCanonicalLimitationsCatalog: [String: String] = [
    "OpenCode Go/deepseek-v4-pro":
        "second turn after read result returns empty stream on the local proxy — server-side limitation"
]

// MARK: — Reasoning expectation

/// ModelFormatConfig.detect() already encodes all per-model reasoning semantics via keyword
/// matching, so there is no need for a separate switch here.  Delegate directly.
private func requestedReasoningExpectation(for modelID: String) -> ReasoningExpectation {
    ModelFormatConfig.detect(for: modelID).supportsReasoningContent ? .structured : .none
}

// MARK: — Catalog (server-side model list)

private func requestedModelCatalog() async throws -> Set<String> {
    var ids = try await liveFetchModelIDs(from: .local)

    if let deepseekIDs = try? await liveFetchModelIDs(from: .deepseek) {
        for id in deepseekIDs {
            ids.append(id)
            ids.append("DeepSeek/\(id)")
        }
    }
    if let atlascloudIDs = try? await liveFetchModelIDs(from: .atlascloud) {
        for id in atlascloudIDs {
            ids.append(id)
            ids.append("AtlasCloud/\(id)")
        }
    }
    return Set(ids)
}

// MARK: — Probe helpers

private func requestedChatProbe(
    _ modelID: String,
    prompt: String = "Reply with exactly OK",
    maxTokens: Int = 160,
    thinkingEnabled: Bool = true
) async throws -> (content: String, reasoning: String) {
    try await liveStreamChat(
        modelID: modelID,
        endpointKind: liveEndpointKind(for: modelID),
        messages: [Message(role: .user, content: [.text(TextContent(text: prompt))])],
        maxTokens: maxTokens,
        thinkingEnabled: thinkingEnabled
    )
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
    let registry = ToolRegistry(tools: [
        ReadTool(workingDirectory: requestedMatrixWorkingDir),
        WriteTool(workingDirectory: requestedMatrixWorkingDir),
        ShellTool(workingDirectory: requestedMatrixWorkingDir)
    ])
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
            // Only capture final content / reasoning from terminal (non-tool-call) turns.
            // Tool-call turns contain reasoning that was produced *during* the tool loop, not
            // the model's final summary — capturing that reasoning would mask a missing terminal
            // response (e.g. deepseek-v4-pro calls read then produces an empty second turn).
            let hasToolCalls = msg.content.contains {
                if case .toolCall = $0 { return true }
                return false
            }
            if !hasToolCalls {
                finalContent = msg.contentText
                reasoningContent = msg.content.compactMap { block in
                    if case let .thinking(content) = block { return content.thinking }
                    return nil
                }.joined(separator: "")
            }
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

    if !toolsExecuted.isEmpty, finalContent.isEmpty, reasoningContent.isEmpty {
        issues.append("executed \(toolsExecuted.count) tool(s) but produced no final text response")
    }

    if
        modelID.lowercased().contains("phi-4"),
        !reasoningContent.isEmpty, finalContent.isEmpty, toolsExecuted.isEmpty
    {
        issues.append("returned reasoning only without tool use or final answer")
    }

    return issues
}

// MARK: — Chat path

@Suite(.serialized)
struct RequestedModelMatrixChatTests {
    @Test
    func `catalog models produce response or reasoning on chat path`() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()

            for entry in requestedCatalogModelCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Missing catalog model: \(entry.modelID)")
                    continue
                }

                let result = try await requestedChatProbeWithRetry(entry.modelID)
                let total = result.content.count + result.reasoning.count
                print(
                    "[chat][\(entry.category)] \(entry.modelID): reasoning=\(result.reasoning.count) content=\(result.content.count)"
                )
                if total == 0, let limitation = requestedKnownLocalOutputLimitations[entry.modelID] {
                    print("[chat][\(entry.category)] \(entry.modelID): known limitation — \(limitation)")
                    continue
                }
                #expect(total > 0, "\(entry.modelID) should produce chat output")
            }
        }
    }

    @Test
    func `local models produce response or reasoning on chat path`() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()
            let localCases = try await requestedFetchLocalModelCases()

            for entry in localCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Local model not in catalog: \(entry.modelID)")
                    continue
                }

                let result = try await requestedChatProbeWithRetry(entry.modelID)
                let total = result.content.count + result.reasoning.count
                print(
                    "[chat][\(entry.category)] \(entry.modelID): reasoning=\(result.reasoning.count) content=\(result.content.count)"
                )
                if total == 0, let limitation = requestedKnownLocalOutputLimitations[entry.modelID] {
                    print("[chat][\(entry.category)] \(entry.modelID): known limitation — \(limitation)")
                    continue
                }
                #expect(total > 0, "\(entry.modelID) should produce chat output")
            }
        }
    }
}

// MARK: — Agent path

@Suite(.serialized)
struct RequestedModelMatrixAgentTests {
    @Test
    func `catalog models can parse tool use on agent path`() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()

            for entry in requestedCatalogModelCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Missing catalog model: \(entry.modelID)")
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

    @Test
    func `local models can parse tool use on agent path`() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()
            let localCases = try await requestedFetchLocalModelCases()

            for entry in localCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Local model not in catalog: \(entry.modelID)")
                    continue
                }

                let result = try await requestedAgentProbe(entry.modelID)
                print(
                    "[agent][\(entry.category)] \(entry.modelID): tools=\(result.toolsExecuted) reasoning=\(result.reasoningContent.count) final=\(result.finalContent.prefix(200))"
                )
                if
                    entry.modelID.lowercased().contains("phi-4"), result.toolsExecuted.isEmpty,
                    result.finalContent.isEmpty
                {
                    print(
                        "[agent][\(entry.category)] \(entry.modelID): no tool/final output — treating as local model limitation"
                    )
                    continue
                }
                if
                    result.toolsExecuted.isEmpty, result.finalContent.isEmpty,
                    let limitation = requestedKnownLocalOutputLimitations[entry.modelID]
                {
                    print("[agent][\(entry.category)] \(entry.modelID): known limitation — \(limitation)")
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

// MARK: — Reasoning semantics

@Suite(.serialized)
struct RequestedModelReasoningSemanticsTests {
    @Test
    func `catalog models match expected reasoning semantics`() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()
            let reasoningPrompt = "Think step by step: what is 15*7?"

            for entry in requestedCatalogModelCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Missing catalog model: \(entry.modelID)")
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
                    "[reasoning][\(entry.category)] \(entry.modelID): expectation=\(expectation) reasoning=\(reasoning.count) content=\(content.count) thinkTags=\(extracted.hasThinking)"
                )

                switch expectation {
                case .structured:
                    if reasoning.isEmpty, let limitation = requestedKnownReasoningLimitations[entry.modelID] {
                        print(
                            "[reasoning][\(entry.category)] \(entry.modelID): known limitation — \(limitation)"
                        )
                    } else {
                        #expect(reasoning.count > 0, "\(entry.modelID) should produce structured reasoning_content")
                    }
                case .compatibilityTags:
                    #expect(extracted.hasThinking, "\(entry.modelID) should expose compatibility <think> content")
                    #expect(
                        !extracted.mainContent.isEmpty,
                        "\(entry.modelID) should still produce final response after compatibility thinking"
                    )
                case .none:
                    #expect(reasoning.isEmpty, "\(entry.modelID) should not use structured reasoning_content")
                }
            }
        }
    }

    @Test
    func `local models match expected reasoning semantics`() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()
            let localCases = try await requestedFetchLocalModelCases()
            let reasoningPrompt = "Think step by step: what is 15*7?"

            for entry in localCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Local model not in catalog: \(entry.modelID)")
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
                            "[reasoning][\(entry.category)] \(entry.modelID): transient live error (\(error.localizedDescription)) — skipping"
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
                    "[reasoning][\(entry.category)] \(entry.modelID): expectation=\(expectation) reasoning=\(reasoning.count) content=\(content.count) thinkTags=\(extracted.hasThinking)"
                )

                switch expectation {
                case .structured:
                    if reasoning.isEmpty, let limitation = requestedKnownReasoningLimitations[entry.modelID] {
                        print(
                            "[reasoning][\(entry.category)] \(entry.modelID): known limitation — \(limitation)"
                        )
                    } else {
                        #expect(reasoning.count > 0, "\(entry.modelID) should produce structured reasoning_content")
                    }
                case .compatibilityTags:
                    #expect(extracted.hasThinking, "\(entry.modelID) should expose compatibility <think> content")
                    #expect(
                        !extracted.mainContent.isEmpty,
                        "\(entry.modelID) should still produce final response after compatibility thinking"
                    )
                case .none:
                    #expect(reasoning.isEmpty, "\(entry.modelID) should not use structured reasoning_content")
                }
            }
        }
    }
}

// MARK: — Canonical prompt (full write/read/shell workflow)

@Suite(.serialized)
struct RequestedReferenceCanonicalPromptTests {
    @Test
    func `catalog models complete the canonical prompt consistently`() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()

            for entry in requestedCatalogModelCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Missing catalog model: \(entry.modelID)")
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
                if let limitation = requestedKnownCanonicalLimitationsCatalog[entry.modelID], !inconsistencies.isEmpty {
                    print(
                        "[canonical][\(entry.category)] \(entry.modelID): known limitation — \(limitation); inconsistencies=\(inconsistencies)"
                    )
                    continue
                }
                for inconsistency in inconsistencies {
                    Issue.record("\(entry.modelID): \(inconsistency)")
                }
            }
        }
    }

    @Test
    func `local models complete the canonical prompt consistently`() async throws {
        try await withLiveServerLock {
            let catalog = try await requestedModelCatalog()
            let localCases = try await requestedFetchLocalModelCases()

            for entry in localCases {
                guard catalog.contains(entry.modelID) else {
                    Issue.record("Local model not in catalog: \(entry.modelID)")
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
                        "[canonical][\(entry.category)] \(entry.modelID): known limitation — \(limitation); inconsistencies=\(inconsistencies)"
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
