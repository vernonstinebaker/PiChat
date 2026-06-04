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

## Self-Review Checklist — All Complete ✅

- Provider.api property removed
- StreamOptions.headers moved to OpenAIProvider
- Agent.runLoop decomposed into private methods
- normalizeAssistantContent redundant call removed
- print() replaced with os_log in integration tests

---

## Quality & Infrastructure Track — Remaining

### Improved Markdown Rendering (MEDIUM) — REVERTED

**Attempted** (2026-06-04): `AttributedString(markdown:)` for text blocks + custom table extraction/rendering.
**Reverted**: the markdown rendering degraded readability — `AttributedString` font sizes were inconsistent, table alignment strategies (native, monospaced, cell-by-cell) all looked worse than plain text.

If retried, consider a dedicated markdown UI package (e.g. `swift-markdown-ui`) or an `NSTextView`/`WKWebView` approach. Plain text with `CodeBlockParser` code blocks is currently the most readable option.

---

### Phase 8: Code Coverage (MEDIUM) — CLARIFIED

Coverage is available via `xcodebuild` flags + `xccov`. No CI pipeline changes required.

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
