# PiChat Remaining Work

Phases 1–26 and 28 (partial) are complete and committed. This document tracks
only work that has not yet been implemented.

---

## Parity Track — Remaining

### Phase 1: Test Environment Cleanup (Test Harness Responsibility) (MEDIUM)

**Problem**  
Automated tests (especially UI tests, factory tests, and integration tests) create many temporary artifacts:
- Test sessions
- Test provider profiles
- Test MCP server configurations
- Stuck test flags (`PICHAT_UI_TEST_MODE`, etc.)
- Temporary export/import files

These artifacts pollute the developer's environment and make it difficult to work with a clean state between test runs.

**Goal**  
Ensure that all tests clean up after themselves. The test harness (not the main application) should be responsible for removing test-created data at the end of test runs or test suites.

**Scope of Cleanup**
- Remove sessions created during testing (especially those with generic test titles or no meaningful user content).
- Remove provider profiles created by tests.
- Remove MCP server entries added during UI or integration tests.
- Reset any test-related environment variables or flags that may have been left behind.
- Clean up temporary files created during testing.

**Requirements**
- Cleanup logic must live in the **test harness**, not in the production application code.
- Tests should clean up after themselves (in `tearDown`, `defer`, or equivalent).
- The mechanism must be safe — real user data must never be at risk.
- Consider adding a clear marker (e.g. a metadata field or naming convention) on test-created items to make reliable cleanup easier in the future.

**Acceptance Criteria**
- After running the full test suite, the developer’s environment is left in a clean state with no test artifacts remaining.
- No production code path performs automatic deletion of sessions, profiles, or MCP servers.
- Tests are responsible for their own cleanup.

---

### Phase 4 (Revised): Initial Workspace Context from Key Files (MEDIUM)

---

### Phase 2: Reliable Session Persistence (HIGH)

**Problem**  
Sessions sometimes appear to lose information or context between app restarts or after long conversations. This suggests that session state is not being persisted reliably, especially during long-running agent turns with many tool calls.

**Goal**  
Ensure that `AgentSession` state is persisted at the end of every turn, and also at regular intermediate points during long turns (e.g., every N tool calls or after significant state changes).

**Requirements**
- Persist the session after every complete turn (after the agent finishes responding to a user message).
- During long agent turns, persist the session periodically — for example, after every 5–10 tool calls, or after any tool that modifies files.
- The persistence must be robust (use the existing `SessionStore` or `PersistenceIO` actor).
- Avoid excessive disk writes — batch or debounce if necessary, but never lose critical state.
- The session must survive app crashes or forced quits as much as possible.

**Acceptance Criteria**
- After a long agent turn with 20+ tool calls, restarting the app shows the full conversation history and the agent’s final state.
- No more reports of “lost messages” or “context disappearing” after normal usage.
- Intermediate saves during long turns do not cause noticeable UI lag.

**Files to modify**
- `Sources/PiChat/Core/AppState.swift`
- `Sources/PiChat/Agent/Agent.swift` (add persistence hooks after turns and at intermediate points)
- `Sources/PiChat/Core/Agent/SessionStore.swift` or `PersistenceIO.swift`
- `Tests/PiChatTests/SessionStoreTests.swift` (add stress tests for long sessions)

---

### Phase 3: Custom PATH Entries in Settings (MEDIUM)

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

### Phase 7: Portable Integration Test Config (MEDIUM) — COMPLETE

Hostname-based fallbacks removed. Configuration now relies on environment variables only.

### Phase 8: Code Coverage (MEDIUM) — CLARIFIED

Coverage is available via `xcodebuild` flags + `xccov`. No CI pipeline changes required.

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
