# PiChat Remaining Work

Phases 1–25 and 28 (partial) are complete and committed. This document tracks
only work that has not yet been implemented.

---

## Parity Track — Remaining

### Phase 14: VCR Recording (HIGH)

**Problem**: Integration tests hit real APIs. No deterministic replay. Flaky
tests when network is slow or services down.

```
RED:  Write test: URLSession records request/response to cassette
GREEN: Implement VCRRecorder — intercept URLSession, record request +
       response, write to .vcr cassette file (JSON)
RED:  Write test: playback mode replays recorded response
GREEN: Implement VCRPlayer — match incoming request to cassette, return
       recorded response. Support fuzzy matching (URL, method, body hash).
RED:  Write test: missing cassette falls through to network
GREEN: VCR mode enum: .record, .playback, .passthrough
```

**Files**:
- `Sources/PiChat/Test/VCRRecorder.swift`
- `Sources/PiChat/Test/VCRPlayer.swift`
- `Sources/PiChat/Provider/SSESession.swift` (inject VCR intercept)
- `Tests/PiChatTests/ToolTests/VCRTests.swift`

---

### Phase 15: Semantic Context Bundle (HIGH)

**Problem**: Agent has no workspace awareness. It can't see project structure,
relevant files, or recent changes.

```
RED:  Write test: build context from workspace directory
GREEN: Implement WorkspaceContextBuilder — walk project directory
       (respect .gitignore), identify key files, generate summary
RED:  Write test: context respects token budget
GREEN: Add token-aware truncation to context builder
RED:  Write test: git diff injects recent changes
GREEN: Integrate with git status for active changes
```

**Files**:
- New: `Sources/PiChat/Context/WorkspaceContextBuilder.swift`
- `Sources/PiChat/Agent/Agent.swift` (inject context into system prompt)
- `Tests/PiChatTests/ContextTests/WorkspaceContextTests.swift`

---

### Phase 16: Tool Execution Events (MEDIUM)

**Problem**: Only `toolExecutionStart`/`toolExecutionEnd` events. No streaming
tool progress in UI.

```
RED:  Write test: long-running tool yields progress events
GREEN: Add ToolExecutionEvent enum: .started, .progress, .completed, .failed
RED:  Write test: ShellTool streams stdout as progress events
GREEN: Modify ShellTool to yield progress via continuation
```

**Files**:
- `Sources/PiChat/Agent/Event.swift` (add progress event)
- `Sources/PiChat/Agent/Tools/ShellTool.swift` (stream stdout)
- `Sources/PiChat/UI/AgentTimelineViews.swift` (render progress)
- `Tests/PiChatTests/AgentTests/AgentTests.swift`

---

## Quality & Infrastructure Track — Remaining

### Phase 26: Portable Integration Test Config (MEDIUM)

**Problem**: `LiveTestConfiguration.swift` has hardcoded hostname checks
(`vdsmacbookair` at line 28) and non-portable paths (`/Volumes/...`).

```
RED:  Write test that verifies config resolution from env vars only
GREEN: Remove hostname-based fallbacks; resolve endpoint from
       PICHAT_TEST_ENDPOINT_URL and PICHAT_TEST_AUTH_TOKEN env vars only.
       Remove hardcoded /Volumes/... paths.
```

**Files**:
- `Tests/PiChatIntegrationTests/LiveTestConfiguration.swift`

---

### Phase 27: Code Coverage CI (MEDIUM)

**Problem**: No coverage metrics or gates in CI.

```
GREEN: Add coverage export step to CI workflow:
       xcrun xccov view --report --json > coverage.json
       Fail if PIChat target coverage < 70%
GREEN: Create Scripts/coverage-report.sh
```

**Files**:
- `.gitea/workflows/macos-tests.yml`
- `Scripts/coverage-report.sh`

---

## Self-Review Checklist — Remaining Items

### Provider.api property

`Provider.api` is set to `"openai-completions"` in all cases with no branching.
Remove or make meaningful.

### StreamOptions.headers

Custom headers are a network concern, not an LLM options concern.
Move to transport layer.

### Agent.runLoop decomposition

Break the 350-line method into 5–6 private methods:
systemPrompt building, tool execution, batch scheduling, error recovery,
stream processing.

### normalizeAssistantContent triple-call

Lines 287, 301, and 334 of `Agent.swift` call
`normalizeAssistantContent(&assistantMessage.content)` redundantly.
Remove unnecessary calls.

### print() in integration tests

Replace `print(...)` statements in `IntegrationTests.swift` and
`RequestedModelMatrixTests.swift` with `os_log`.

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
