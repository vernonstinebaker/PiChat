# PiChat Remaining Work

All planned phases (1–32) are complete. No remaining work is tracked here.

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
- Phase 31: Context Window Management — per-model detection, compactor wired
  to `triggerFraction * contextWindow`, token-usage badge in chat input.
  Source of truth is `ModelCatalog.resolvedContextWindow(for:)` which
  resolves `context_length` from the proxy's `/v1/models` response
  (see llmserverplus `feat: expose context_length on /v1/models responses`)
  → `ModelFormatConfig` heuristic → 32K default. The Settings → General →
  Context picker that was originally part of this phase was removed in
  `1fb0b96` because a per-model value had no business living in a global
  Settings pane ✅
- Phase 32: Connection resilience — `OpenAIProvider` retries once on
  `URLError.networkConnectionLost` during initial connection; base URL is
  appended to `PiChatError` message for `URLError`s so users can see which
  endpoint failed ✅
- Cross-repo: Proxy-side `context_length` plumbing — `llmserverplus`
  commit `e0b5233c` exposes `context_length` in its `/v1/models`
  response (parsed from OpenRouter, which serves it for 344/344 models);
  `llmserverplus/TODO.md` tracks the deferred work for local MLX/GGUF
  context detection ✅

## Self-Review Checklist — All Complete ✅

- Provider.api property removed
- StreamOptions.headers moved to OpenAIProvider
- Agent.runLoop decomposed into private methods
- normalizeAssistantContent redundant call removed
- print() replaced with os_log in integration tests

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
