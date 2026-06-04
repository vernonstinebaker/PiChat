# PiChat Remaining Work

Phases 1–26 and 28 (partial) are complete and committed. This document tracks
only work that has not yet been implemented.

---

## Parity Track — Remaining

### Phase 15 (Revised): Initial Workspace Context from Key Files (MEDIUM)

**Background**  
The original "Semantic Context Bundle" (heavy project summarization on every turn) is **not** required. Workspace context is already provided via the file selector in the message panel.

**Enhancement**  
When a workspace root is selected (or on first load of a project), automatically look for the following files in priority order and inject their content as initial context:

1. `AGENTS.md`
2. `README.md`

Only the first file found should be used. The content should be injected once when the workspace context is first established (similar to how MCP servers receive their configuration). No ongoing summarization or token-budget management is needed unless explicitly requested later.

**Files**:
- `Sources/PiChat/Core/AppState.swift` (or a new `WorkspaceContext` helper)
- `Sources/PiChat/Agent/Agent.swift` (consume the initial context)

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

### Phase 17 (New): Custom PATH Entries in Settings (MEDIUM)

**Problem**  
The shell environment used by the `shell` tool has a very limited `$PATH`. On many developer machines the default path does not include common locations such as `$HOME/bin`, `/opt/homebrew/bin`, or `/usr/local/bin`. This forces users to use absolute paths for many common tools.

**Goal**  
Add a new section in **Settings → Tools** (or a new "Environment" pane) that allows the user to append additional directories to the `PATH` used when executing shell commands. The UI should feel similar to how MCP server arguments are configured (a list of strings that can be added/removed/reordered).

**Requirements**
- Store the list of extra PATH entries in the existing settings persistence (UserDefaults or the settings file).
- When the `shell` tool (or any future tool that spawns a process) creates its environment, it must prepend the user-supplied directories to `$PATH`.
- The feature must be off by default (empty list) so existing behavior is unchanged.
- The list should support the usual operations: add, remove, reorder, and clear.
- Changes should take effect immediately for new shell invocations (no restart required).
- The implementation must be safe — only valid directory paths should be accepted (basic validation on add is acceptable).

**Acceptance Criteria**
- A new setting "Additional PATH directories" exists.
- Adding `/opt/homebrew/bin` and `$HOME/bin` causes `which node` or `which brew` to succeed inside the `shell` tool when those tools live in those locations.
- Removing an entry reverts the behavior for subsequent shell calls.
- No regression in existing shell tool behavior when the list is empty.

**Files to modify / create**
- `Sources/PiChat/Core/Models/AppSettings.swift` (or equivalent) – add storage for the path list.
- `Sources/PiChat/UI/SettingsView.swift` – add UI section (modeled after MCP argument list).
- `Sources/PiChat/Agent/Tools/ShellTool.swift` – read the setting and construct the `PATH` environment variable when launching processes.
- `Tests/PiChatTests/ToolTests/ShellToolTests.swift` – add tests for PATH augmentation.

**Notes**
- The setting should be stored as an array of strings.
- Environment variable expansion (e.g. `$HOME`) is optional but nice to have.
- This feature is independent of MCP server configuration.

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
