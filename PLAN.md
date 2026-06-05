# PiChat Remaining Work

Phases 1–26 and 28 are complete. This document tracks only work that has
not yet been implemented or was intentionally reverted.

---

## Completed Phases (for reference)

- Phase 1: Test Environment Cleanup ✅
- Phase 2: Reliable Session Persistence ✅
- Phase 3: Custom PATH Entries ✅
- Phase 4 (Revised): Initial Workspace Context ✅
- Phase 7: Portable Integration Test Config ✅
- Markdown Rendering (pivoted to `textual` library) ✅
- Phase 29: Conversation history preservation across agent rebuilds ✅
- Phase 30: Local-aware request timeout default ✅

## Self-Review Checklist — All Complete ✅

- Provider.api property removed
- StreamOptions.headers moved to OpenAIProvider
- Agent.runLoop decomposed into private methods
- normalizeAssistantContent redundant call removed
- print() replaced with os_log in integration tests

---

## Phase 31: Context Window Management

**Goal:** PiChat currently has no awareness of each model's actual context
window. Conversation history grows unbounded (up to `MAX_AGENT_MESSAGES = 1000`)
and compaction uses a fixed 32K token threshold. This phase introduces a
per-model context window setting, wires the compactor to respect it, and
adds token-usage visibility in the UI.

### Why now

Local models (MLX) have small context windows (4K–8K). Cloud models range
from 8K (older GPT) to 200K+ (Claude Sonnet 4.6, Gemini). The current
fixed 32K threshold is too low for 200K models (wastes capacity) and too
high for 4K local models (truncation/compaction never fires before the
model errors out). Users have no visibility into how much of their context
window they've used.

### Architecture

1. **Context window source of truth: the model catalog.**
   `ModelFormatConfig` (or its successor) already knows per-model
   capabilities. Extend it with `contextWindow: Int?` (nil = unknown).
   Seed values from the model catalog and the local proxy's `/v1/models`
   response. Fallback heuristic: if the model ID contains a number
   (e.g., `gpt-4-32k`, `claude-3-200k`), use that. Otherwise 32K.

2. **New `AppState.contextWindow: Int` setting** (default 32_768).
   Auto-populated from the model catalog on model selection. User can
   override in Settings → General → Context. Persisted in UserDefaults
   under key `"contextWindow"`.

3. **Compactor becomes context-window-aware.**
   `SessionCompactor` gains a `contextWindow: Int` parameter and a
   `triggerFraction: Double = 0.8` (compact when estimated tokens exceed
   80% of the window). The fixed `tokenThreshold: Int = 32000` parameter
   is removed or repurposed as the fallback when `contextWindow` is
   unknown. The compactor must also receive the actual `contextWindow`
   from `AgentConfig` — add `contextWindow: Int?` to `AgentConfig`.

4. **Token usage in the UI.**
   Show a small badge in the chat input area: `~12.4K / 128K tokens (10%)`.
   Update on each `messageEnd` event. Use `estimateTokens()` from
   `SessionCompactor.swift:4` for the numerator. This is a visual cue,
   not a hard enforcement — the compactor handles enforcement.

### Files to touch

- `Sources/PiChat/Core/Models/ModelFormatConfig.swift` — add `contextWindow: Int?`
- `Sources/PiChat/Core/AppState.swift` — add `contextWindow` property, load/save
- `Sources/PiChat/Agent/Agent.swift` — add `contextWindow` to `AgentConfig`,
  pass to `SessionCompactor`
- `Sources/PiChat/Tool/SessionCompactor.swift` — accept `contextWindow`,
  trigger at `triggerFraction * contextWindow`
- `Sources/PiChat/UI/SettingsView.swift` — add Context section in General
  pane (number stepper or text field, 1K–1M range)
- `Sources/PiChat/UI/AgentChatView.swift` — token usage badge near input
- `Tests/PiChatTests/ContextWindowTests.swift` — new test file

### TDD test plan

Write these tests first (all should fail before implementation):

1. `ModelFormatConfigDetectsContextWindowFromModelID` — `gpt-4-32k` → 32_768,
   `claude-3-200k` → 200_000, unknown → nil
2. `AppStateContextWindowPersistsAcrossLoads` — set to 64_000, recreate
   AppState, assert 64_000
3. `SessionCompactorTriggersAtContextWindowFraction` — messages totalling
   40K tokens, contextWindow 50K, triggerFraction 0.8 → compactor fires
   (40K > 0.8 * 50K = 40K, use 40_001 to be safe)
4. `SessionCompactorSkipsWhenUnderContextWindowFraction` — messages totalling
   30K, contextWindow 50K, triggerFraction 0.8 → compactor returns nil
5. `SessionCompactorFallsBackToThresholdWhenWindowUnknown` — contextWindow
   nil, messages over old 32K threshold → compactor still fires
6. `AgentPassesContextWindowToCompactor` — verify `AgentConfig.contextWindow`
   is threaded into the compactor call in `runLoop`

### Implementation order

1. Extend `ModelFormatConfig` with `contextWindow` + tests
2. Add `contextWindow` to `AgentConfig` + `SessionCompactor` + tests
3. Add `contextWindow` to `AppState` (load/save/default) + tests
4. Add Context section to SettingsView (manual override)
5. Add token usage badge to AgentChatView (visual only, no enforcement)
6. Wire `AppState.contextWindow` → `AgentConfig.contextWindow` in
   `AgentViewModel.send` (alongside `applyConfig`)

### Quality gates

Run before commit:

```bash
swiftlint --strict
swiftformat --lint Sources
periphery scan
xcodebuild test -project PIChat.xcodeproj -scheme PIChat \
  -destination 'platform=macOS' -only-testing:PIChatUnitTests \
  -resultBundlePath /tmp/PIChat-unit.xcresult
xcrun xccov view --report /tmp/PIChat-unit.xcresult
```

### Out of scope (defer)

- Summarization quality (current "[Earlier conversation summary: ...]"
  is fine for v1; improve in a follow-up)
- Per-message token counts from the provider's usage field (we have it
  in `ChatUsage` but don't use it for per-message accounting yet)
- Hard truncation when over the window (current behavior: compaction
  summary + preserve recent is good enough)
- Context window detection from the OpenAI-compatible `/v1/models` endpoint
  (the local proxy may not return this; catalog seeding is sufficient for v1)

### Commit

```
phase 31: context window management (model detection, compactor, UI badge)
```

---

## Verification Checklist

After each phase, run:

```bash
swift build
swift test --filter PIChatTests
PICHAT_LOCAL_TEST_SERVER=http://vdsmini:5801 swift test --filter PiChatIntegrationTests
```

## Commit Convention

```
phase N: <summary>
```
