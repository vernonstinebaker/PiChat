import Foundation
@testable import PiChat
import Testing

// MARK: - ModelFormatConfig.contextWindow detection

struct ModelFormatConfigContextWindowTests {
    @Test func `detects context window from GPT 4 32 k`() {
        let config = ModelFormatConfig.detect(for: "openai/gpt-4-32k")
        #expect(config.contextWindow == 32768)
    }

    @Test func `detects context window from claude 200 k`() {
        let config = ModelFormatConfig.detect(for: "anthropic/claude-3-200k")
        #expect(config.contextWindow == 200_000)
    }

    @Test func `detects context window from local phi 4 8 k`() {
        let config = ModelFormatConfig.detect(for: "lmstudio-community/Phi-4-8k-Instruct")
        #expect(config.contextWindow == 8192)
    }

    @Test func `unknown model returns nil context window`() {
        let config = ModelFormatConfig.detect(for: "some-unknown-model-xyz")
        #expect(config.contextWindow == nil)
    }

    @Test func `fallback context window is 32 k`() {
        let config = ModelFormatConfig.detect(for: "meta-llama/Llama-3-8B-Instruct")
        #expect(config.contextWindow == 32768)
    }
}

// MARK: - SessionCompactor context-window-aware triggering

struct SessionCompactorContextWindowTests {
    private func makeMessages(tokenCount: Int, role: MessageRole = .user) -> [Message] {
        // chars arm of estimateTokens dominates for dense text: chars / 3.6
        let text = String(repeating: "x", count: Int(Double(tokenCount) * 3.6))
        return [Message(role: role, content: [.text(TextContent(text: text))])]
    }

    @Test func `compactor triggers above context window fraction`() {
        // 40_001 tokens > 0.8 * 50_000 = 40_000
        let messages = makeMessages(tokenCount: 40001)
        let compactor = SessionCompactor(contextWindow: 50000, triggerFraction: 0.8)
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil, "Should compact when over 80% of 50K context window")
    }

    @Test func `compactor skips when under context window fraction`() {
        // 30_000 tokens < 0.8 * 50_000 = 40_000
        let messages = makeMessages(tokenCount: 30000)
        let compactor = SessionCompactor(contextWindow: 50000, triggerFraction: 0.8)
        let result = compactor.compactIfNeeded(messages)
        #expect(result == nil, "Should not compact when under 80% of 50K context window")
    }

    @Test func `compactor falls back to threshold when window unknown`() {
        // 33_000 tokens > default threshold 32_000
        let messages = makeMessages(tokenCount: 33000)
        let compactor = SessionCompactor(contextWindow: nil, fallbackThreshold: 32000)
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil, "Should compact using fallback threshold when window is nil")
    }

    @Test func `compactor skips under fallback threshold`() {
        // 30_000 tokens < 32_000 fallback
        let messages = makeMessages(tokenCount: 30000)
        let compactor = SessionCompactor(contextWindow: nil, fallbackThreshold: 32000)
        let result = compactor.compactIfNeeded(messages)
        #expect(result == nil)
    }

    @Test func `compactor respects small context window`() {
        // 7000 tokens > 0.8 * 8192 = 6553
        let messages = makeMessages(tokenCount: 7000)
        let compactor = SessionCompactor(contextWindow: 8192, triggerFraction: 0.8)
        let result = compactor.compactIfNeeded(messages)
        #expect(result != nil, "Small-window models should compact early")
    }
}

// MARK: - AgentConfig.contextWindow threading

struct AgentConfigContextWindowTests {
    @Test func `agent config context window defaults to nil`() {
        let config = AgentConfig()
        #expect(config.contextWindow == nil)
    }

    @Test func `agent config context window can be set`() {
        let config = AgentConfig(contextWindow: 128_000, compactionTriggerFraction: 0.9)
        #expect(config.contextWindow == 128_000)
        #expect(config.compactionTriggerFraction == 0.9)
    }

    @Test func `agent config context window fraction clamped to valid range`() {
        let config = AgentConfig(contextWindow: 128_000, compactionTriggerFraction: 1.5)
        #expect(config.compactionTriggerFraction == 1.0)
    }
}

// MARK: - AppState.resolvedContextWindow

struct AppStateContextWindowTests {
    @MainActor
    private func makeState() -> (AppState, String, URL) {
        let suiteName = "pichat-contextwindow-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let sessionDir = isolatedSessionDirectory()
        return (
            AppState(credentialStore: InMemoryCredentialStore(), defaults: defaults, sessionDirectory: sessionDir),
            suiteName,
            sessionDir
        )
    }

    @MainActor
    private func cleanup(_ suiteName: String, _ sessionDir: URL) {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: sessionDir)
    }

    @MainActor
    @Test func `resolved context window prefers catalog entry over heuristic`() {
        let (state, suite, sessionDir) = makeState()
        defer { cleanup(suite, sessionDir) }
        let profileID = "openrouter"
        state.cachedModelCatalogs[profileID] = ModelCatalog(
            local: [],
            remote: [],
            contextLengths: ["x-ai/grok-4.3": 1_000_000]
        )

        #expect(state.resolvedContextWindow(for: "x-ai/grok-4.3", profileID: profileID) == 1_000_000)
    }

    @MainActor
    @Test func `resolved context window falls back to heuristic when catalog missing`() {
        let (state, suite, sessionDir) = makeState()
        defer { cleanup(suite, sessionDir) }

        // gpt-4-32k → "32k" pattern → 32_768
        #expect(state.resolvedContextWindow(for: "gpt-4-32k", profileID: "any") == 32768)
    }

    @MainActor
    @Test func `resolved context window falls back to 32 k when both missing`() {
        let (state, suite, sessionDir) = makeState()
        defer { cleanup(suite, sessionDir) }

        #expect(state.resolvedContextWindow(for: "totally-unknown-xyz", profileID: "any") == 32768)
    }

    @MainActor
    @Test func `resolved context window finds entry across profile catalogs`() {
        let (state, suite, sessionDir) = makeState()
        defer { cleanup(suite, sessionDir) }
        state.cachedModelCatalogs["provider-a"] = ModelCatalog(
            local: [],
            remote: [],
            contextLengths: ["shared-model": 128_000]
        )

        // No profileID specified — should still find the entry
        #expect(state.resolvedContextWindow(for: "shared-model") == 128_000)
    }
}
