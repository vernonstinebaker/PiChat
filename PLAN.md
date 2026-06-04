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

### Phase 18 (New): Prompt Complexity Router using Embedded Small Model (HIGH)

**Problem**  
Users currently have to manually choose which model to use for each request. This leads to either over-paying for simple prompts or getting poor results on complex ones. We want an intelligent, automatic routing layer that classifies the prompt complexity and selects an appropriate upstream model accordingly.

**Goal**  
Embed a small, fast, local model (e.g. a 1B–3B or 7B quantized model runnable on-device or locally) whose sole job is to analyze the incoming user prompt and output a complexity classification. Based on that classification, the system automatically routes the request to an appropriate model:

| Complexity     | Target Model Category                          | Examples                                      |
|----------------|------------------------------------------------|-----------------------------------------------|
| Simple         | Small / fast / free                            | Tiny local model, free tier, very cheap       |
| Low            | Mid-weight local or somewhat fast/free         | ~30B local MLX model, fast free online model  |
| Medium         | Cloud-based low-cost "flash-style" model       | Gemini Flash, Claude 3.5 Haiku, Qwen3-Flash   |
| Complex        | Higher-end but still cost-efficient online     | MiMo-Pro/Omni, DeepSeek-v4-pro, Qwen3-Max     |
| Highly Complex | Top-tier frontier model                        | GPT-5.5 / Claude Opus / Grok-4.3 / o3-pro     |

**Requirements**
- The small router model must run locally (MLX, llama.cpp, or similar) with very low latency.
- It should output a structured classification (e.g. `simple | low | medium | complex | highly_complex`).
- The routing decision must be made before the main model call.
- The system must still allow the user to override the chosen model manually.
- The router should be configurable (users can choose which model is used for each complexity tier).
- The implementation should be modular so the router model can be swapped later.

**Acceptance Criteria**
- A simple prompt like "What is 2+2?" is routed to a small/fast model.
- A medium prompt (typical coding task) is routed to a flash-style model.
- A highly complex reasoning or multi-step agent task is routed to a top-tier model.
- The user can still force any model they want via the model selector.

**Files / Areas to modify**
- New: `Sources/PiChat/Routing/PromptComplexityRouter.swift` (or similar)
- New: `Sources/PiChat/Routing/ComplexityClassifier.swift` (calls the small local model)
- `Sources/PiChat/Core/AppState.swift` or `ProviderService.swift` – integrate routing decision
- `Sources/PiChat/UI/ModelPickerView.swift` – show routed model + allow override
- Settings UI for mapping complexity levels → models
- `Tests/PiChatTests/RoutingTests/` (new test directory)

**Notes**
- The small router model should be lightweight enough to run on consumer hardware with negligible added latency.
- Consider caching the complexity classification for identical or very similar prompts.
- This feature is a high-value UX improvement and should be prioritized after the revised Phase 15.

---

## Parity Track — Remaining

### Phase 19 (Augmented): Comprehensive Test Environment Cleanup on Launch (MEDIUM)

**Problem**  
During automated testing (especially UI tests and factory tests), many temporary artifacts are created:
- Test sessions
- Test provider profiles
- Test MCP server configurations
- Various test flags and environment state

These artifacts pollute the UI and settings on every app launch, making development and daily use unpleasant.

**Goal**  
On application launch, perform a safe, one-time cleanup of all test-created data while preserving real user data.

**Scope of Cleanup**
- **Sessions**: Remove sessions that were clearly created by tests (e.g., titles like "Test Session", "New Session", or sessions with no user messages and very short lifetime). Never delete sessions the user has renamed or interacted with meaningfully.
- **Provider Profiles**: Remove any provider profiles created during testing (especially those with names or base URLs that match test patterns). Never delete user-created profiles.
- **MCP Servers**: Remove any MCP server entries added during UI tests or integration tests.
- **Test Flags**: Reset any stuck `PICHAT_UI_TEST_MODE` or related environment variables/flags that may have been left behind.
- **Temporary Files**: Clean up any leftover export/import `.pichat` files or other temporary artifacts created during testing.

**Requirements**
- The cleanup must be **safe by default** — when in doubt, keep the data.
- It should run silently on launch.
- It must be idempotent (running multiple times has no negative effect).
- Consider adding a hidden marker (e.g., a metadata flag) on test-created items in the future to make detection more reliable.

**Acceptance Criteria**
- After running the full test suite, restarting the app results in a clean, professional-looking session list and settings.
- No real user data is ever deleted by this process.
- The app starts in a usable state even after heavy test runs.

**Files to modify**
- `Sources/PiChat/App/PiChatApp.swift` (trigger cleanup on launch)
- `Sources/PiChat/Core/AppState.swift`
- `Sources/PiChat/Core/ProviderService.swift`
- `Sources/PiChat/Core/MCPService.swift`
- Possibly add metadata fields to `AgentSession`, `ProviderProfile`, and `MCPServer` for future test tagging.

---

### Phase 20 (New): Reliable Session Persistence (HIGH)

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
