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

// MARK: - AppState.contextWindow persistence

@Suite struct AppStateContextWindowTests {
    @MainActor
    @Test func contextWindowPersistsAcrossLoads() {
        let suiteName = "pichat-contextwindow-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state1 = AppState(credentialStore: InMemoryCredentialStore(), defaults: defaults)
        state1.contextWindow = 64_000
        state1.saveSettings()

        let state2 = AppState(credentialStore: InMemoryCredentialStore(), defaults: defaults)
        #expect(state2.contextWindow == 64_000)
    }

    @MainActor
    @Test func contextWindowDefaultsTo32kWhenUnset() {
        let suiteName = "pichat-contextwindow-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = AppState(credentialStore: InMemoryCredentialStore(), defaults: defaults)
        #expect(state.contextWindow == 32_768)
    }

    @MainActor
    @Test func contextWindowDefaultsTo32kWhenZero() {
        let suiteName = "pichat-contextwindow-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(0, forKey: "contextWindow")
        let state = AppState(credentialStore: InMemoryCredentialStore(), defaults: defaults)
        #expect(state.contextWindow == 32_768)
    }
}
