import Foundation
@testable import PIChat
import Testing

// MARK: - ModelFormatConfig.contextWindow detection

@Suite struct ModelFormatConfigContextWindowTests {
    @Test func detectsContextWindowFromGPT4_32k() {
        let config = ModelFormatConfig.detect(for: "openai/gpt-4-32k")
        #expect(config.contextWindow == 32_768)
    }

    @Test func detectsContextWindowFromClaude200k() {
        let config = ModelFormatConfig.detect(for: "anthropic/claude-3-200k")
        #expect(config.contextWindow == 200_000)
    }

    @Test func detectsContextWindowFromLocalPhi4_8k() {
        let config = ModelFormatConfig.detect(for: "lmstudio-community/Phi-4-8k-Instruct")
        #expect(config.contextWindow == 8_192)
    }

    @Test func unknownModelReturnsNilContextWindow() {
        let config = ModelFormatConfig.detect(for: "some-unknown-model-xyz")
        #expect(config.contextWindow == nil)
    }

    @Test func fallbackContextWindowIs32k() {
        let config = ModelFormatConfig.detect(for: "meta-llama/Llama-3-8B-Instruct")
        #expect(config.contextWindow == 32_768)
    }
}

// MARK: - SessionCompactor context-window-aware triggering

@Suite struct SessionCompactorContextWindowTests {
    private func makeMessages(tokenCount: Int, role: MessageRole = .user) -> [Message] {
        // ~4 chars per token heuristic; produce messages that sum to tokenCount tokens
        let text = String(repeating: "x", count: tokenCount * 4)
        return [Message(role: role, content: [.text(TextContent(text: text))])]
    }

    @Test func compactorTriggersAboveContextWindowFraction() {
        // 40_001 tokens > 0.8 * 50_000 = 40_000
        let messages = makeMessages(tokenCount: 40_001)
        let compactor = SessionCompactor(contextWindow: 50_000, triggerFraction: 0.8)
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil, "Should compact when over 80% of 50K context window")
    }

    @Test func compactorSkipsWhenUnderContextWindowFraction() {
        // 30_000 tokens < 0.8 * 50_000 = 40_000
        let messages = makeMessages(tokenCount: 30_000)
        let compactor = SessionCompactor(contextWindow: 50_000, triggerFraction: 0.8)
        let result = compactor.compactIfNeeded(messages)
        #expect(result == nil, "Should not compact when under 80% of 50K context window")
    }

    @Test func compactorFallsBackToThresholdWhenWindowUnknown() {
        // 33_000 tokens > default threshold 32_000
        let messages = makeMessages(tokenCount: 33_000)
        let compactor = SessionCompactor(contextWindow: nil, fallbackThreshold: 32_000)
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil, "Should compact using fallback threshold when window is nil")
    }

    @Test func compactorSkipsUnderFallbackThreshold() {
        // 30_000 tokens < 32_000 fallback
        let messages = makeMessages(tokenCount: 30_000)
        let compactor = SessionCompactor(contextWindow: nil, fallbackThreshold: 32_000)
        let result = compactor.compactIfNeeded(messages)
        #expect(result == nil)
    }

    @Test func compactorRespectsSmallContextWindow() {
        // 7000 tokens > 0.8 * 8192 = 6553
        let messages = makeMessages(tokenCount: 7000)
        let compactor = SessionCompactor(contextWindow: 8192, triggerFraction: 0.8)
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil, "Small-window models should compact early")
    }
}

// MARK: - AgentConfig.contextWindow threading

@Suite struct AgentConfigContextWindowTests {
    @Test func agentConfigContextWindowDefaultsToNil() {
        let config = AgentConfig()
        #expect(config.contextWindow == nil)
    }

    @Test func agentConfigContextWindowCanBeSet() {
        let config = AgentConfig(contextWindow: 128_000, compactionTriggerFraction: 0.9)
        #expect(config.contextWindow == 128_000)
        #expect(config.compactionTriggerFraction == 0.9)
    }

    @Test func agentConfigContextWindowFractionClampedToValidRange() {
        let config = AgentConfig(contextWindow: 128_000, compactionTriggerFraction: 1.5)
        #expect(config.compactionTriggerFraction == 1.0)
    }
}

// MARK: - AppState.resolvedContextWindow

@Suite struct AppStateContextWindowTests {
    @MainActor
    private func makeState() -> (AppState, String) {
        let suiteName = "pichat-contextwindow-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (AppState(credentialStore: InMemoryCredentialStore(), defaults: defaults), suiteName)
    }

    @MainActor
    private func cleanup(_ suiteName: String) {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    @MainActor
    @Test func resolvedContextWindowPrefersCatalogEntryOverHeuristic() {
        let (state, suite) = makeState()
        defer { cleanup(suite) }
        let profileID = "openrouter"
        state.cachedModelCatalogs[profileID] = ModelCatalog(
            local: [],
            remote: [],
            contextLengths: ["x-ai/grok-4.3": 1_000_000]
        )

        #expect(state.resolvedContextWindow(for: "x-ai/grok-4.3", profileID: profileID) == 1_000_000)
    }

    @MainActor
    @Test func resolvedContextWindowFallsBackToHeuristicWhenCatalogMissing() {
        let (state, suite) = makeState()
        defer { cleanup(suite) }

        // gpt-4-32k → "32k" pattern → 32_768
        #expect(state.resolvedContextWindow(for: "gpt-4-32k", profileID: "any") == 32_768)
    }

    @MainActor
    @Test func resolvedContextWindowFallsBackTo32kWhenBothMissing() {
        let (state, suite) = makeState()
        defer { cleanup(suite) }

        #expect(state.resolvedContextWindow(for: "totally-unknown-xyz", profileID: "any") == 32_768)
    }

    @MainActor
    @Test func resolvedContextWindowFindsEntryAcrossProfileCatalogs() {
        let (state, suite) = makeState()
        defer { cleanup(suite) }
        state.cachedModelCatalogs["provider-a"] = ModelCatalog(
            local: [],
            remote: [],
            contextLengths: ["shared-model": 128_000]
        )

        // No profileID specified — should still find the entry
        #expect(state.resolvedContextWindow(for: "shared-model") == 128_000)
    }
}
