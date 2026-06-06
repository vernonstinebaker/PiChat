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
  to `triggerFraction * contextWindow`, token-usage badge in chat input,
  Settings → General → Context picker (4K–200K) ✅
- Phase 32: Connection resilience — `OpenAIProvider` retries once on
  `URLError.networkConnectionLost` during initial connection; base URL is
  appended to `PiChatError` message for `URLError`s so users can see which
  endpoint failed ✅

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
