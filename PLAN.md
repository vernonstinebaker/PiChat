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
