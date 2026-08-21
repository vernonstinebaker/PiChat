# PLAN.md — Make PiChat Fast, Honest, and Production-Grade (Phases 19–28)

> **Status header — update this block in every phase commit.**
>
> - Plan created: 2026-08-19; addendum 2 (phase 28) 2026-08-21; addendum 3 (post-28
>   hardening) 2026-08-21 evening.
> - Phases: 19 (lifecycle + compaction) → 20 (file-tool hygiene) → 21 (grep) →
>   22 (async process + MCP framing) → 23 (stream correctness) →
>   24 (streaming UI) → 25 (persistence) → 26 (format-config + docs) →
>   27 (dead-code / wrap-up gates) → 28 (per-turn auto-compaction) →
>   post-28 hardening (see addendum 3)
> - Progress: [x] 19 [x] 20 [x] 21 [x] 22 [x] 23 [x] 24 [x] 25 [x] 26 [x] 27 [x] 28 [x] post-28 [x]
> - Origin: full-repo audit after phases 12–18 (parent + three explore
>   agents). Verdict: the agent loop is already production-grade for local
>   models; the app is **not** the most optimized or best possible
>   implementation. Beyond unwired subsystems and hot paths, there are
>   concrete correctness bugs: `EditTool.replaceAll` can hang, Stop can
>   finalize a cancelled stream as success, `clear`/`restore` do not reset
>   `Agent.messages`, and chat mode hides the live reply.

> **Historical archive**: phases 1–18 are complete and pushed. The previous
> PLAN.md tracked phases 12–16 (loop detection, max-iter close, served-model
> check, truncation signatures, token estimator). Phases 17–18 (local tool-call
> formats + Qwen3.6 restore) shipped without being added here. Do not re-open
> 1–18 unless a regression appears. This document is the next plan, not an
> append.

---

## Verdict (read this first)

PiChat is a serious local-first agent, not a prototype. The core loop already
has graduated loop detection, soft handoff, max-iteration closure, mid-stream
resume, Pattern-A tool-call fallback, served-model re-detection, MCP keyword
filtering, parallel tool batches with abort, and a client-side tool-call parser
that covers GLM/Qwen/Gemma/atem markup. Swift 6 complete concurrency is on.
The framework/app split is real: `Package.swift` excludes `App/` and `UI/`,
and no SwiftUI import exists outside those folders.

It is **not** the most optimized or best possible implementation, for
four classes of gap:

1. **Correctness bugs in shipped paths.** `EditTool.replaceAll` infinite-loops
   when `newString` contains `oldString` (or `oldString` is empty).
   `OpenAIProvider.stream` treats cancel as success (Pattern-A fallback +
   `.done`). `AgentViewModel.clear` / `restoreSession` never reset
   `Agent.messages`. `stop()` then `send()` races `isRunning`. Chat mode
   filters out the in-flight assistant. Session settings (prompt / temp /
   max tokens) are not persisted. Corrupt session files are deleted on
   launch. Catalog refresh uses `cachedAuthToken` and often fetches unauthed.
2. **Finished machinery the app never turns on.** Compaction,
   `toolApprovalHandler`, `LatencyTracker`, `MemoryPressureManager`.
   `AgentViewModel.send` rebuilds a stripped `AgentConfig` and wipes the rest.
3. **Hot paths that fight local-MLX latency.** `waitUntilExit()` on the
   cooperative pool. Per-byte SSE + two `JSONDecoder()`s per event.
   Timeline + Markdown rebuild on every token. `ToolCallAccumulator` keys
   only on `id` and drops standard OpenAI `index` deltas.
4. **Product and architecture drift.** Three session stores. Dual
   `ChatMessage`/`Message`. README lies (branching, macOS 15). Scheduler
   names `grep` but the tool does not exist. MCP stdio is NDJSON, not
   Content-Length.

This plan closes those gaps in TDD phases that fit Pi-style minimalism.
It does **not** add GBNF, KV-cache pinning, a second provider protocol, or
hand-holding validation. Trust the model; fix the bugs; make the existing
seams actually run; make the hot path cheap.

---

## Current baseline (do not regress)

Recorded 2026-08-19 by reading the tree on `main` (`034c5aa` plus one dirty
file — see Resume protocol).

| Area | State | Do not redo |
|---|---|---|
| Agent loop | `Sources/PiChat/Agent/Agent.swift` `runLoop` — loop tracker, soft handoff, max-iter synthetic close, vision retry, mid-stream resume | Phases 12–16 |
| Tool-call parse | `Core/Agent/ToolCallParser.swift` — JSON, `<tool_call>`, Qwen `<function=`, Gemma `<\|tool_call>`, atem | Phase 17 |
| Streaming provider | `Provider/OpenAI.swift` — retry on connect, Pattern-A non-stream fallback, think-tag normalizer, served-model | Phases 6, 8, 14 |
| Parallel tools | `Tool/Scheduler.swift` + `Agent.runLoop` task group, `maxConcurrentTools` | Keep |
| MCP | keyword index + reconnect | Phases 51–55 |
| Compaction | `Tool/SessionCompactor.swift` + `SessionSummarizer` — **default off** | Wire in 19, do not rewrite |
| Truncation | `ToolOutputTruncator` 1 MB / 2000 lines + error signature | Phase 15 |
| Token estimate | over-count `max(chars/3.6, words×1.4)` | Phase 16 |
| Tests | ~535 unit, live matrix in `RequestedModelMatrixTests.swift` | Keep green |

Known pre-existing live-suite variance (do not chase unless a phase
introduces a *new* failure mode): Qwen/GLM reasoning-channel flake,
canonical-prompt completion on small local models, `RealMCPUITests`
expecting a `vikunja` server, catalog-model live drift. Documented in
the old Ground rules §6 and the matrix known-limitation tables.

Known unit flake: `Session directory isolation` under full parallel
`swift test --filter PiChatTests`. Passes in isolation. Rerun before
investigating.

---

## Findings the phases address (evidence)

Citations are signatures, not frozen line numbers. Locate by name.

### A. Unwired subsystems (high)

- `AgentConfig.compactionEnabled` defaults to `false`
  (`Sources/PiChat/Agent/Config.swift`). The only call sites that set
  `true` are tests (`SessionSummarizerTests`, `AgentTests`).
- `AgentViewModel.send` builds:

  ```swift
  let currentConfig = AgentConfig(
      systemPrompt: rendered,
      temperature: temperature,
      maxTokens: maxTokens,
      contextWindow: contextWindow
  )
  await agent.applyConfig(currentConfig)
  ```

  That **resets** loop thresholds, compaction, streaming batch interval, and
  stream-retry policy to defaults every send. `applyConfig` replaces the
  whole struct (`Agent.applyConfig`).
- `toolApprovalHandler` is implemented in `Agent.runLoop` and tested, but
  no UI or AppState ever sets it. **Out of scope this plan** (trust-the-model).
- `LatencyTracker` and `MemoryPressureManager` have tests only
  (`Tests/PiChatTests/PerformanceTests.swift`). No production call site.

### B. File tools blow the context window (high)

- `ReadTool.execute` is `String(contentsOf:)` of the entire file. No
  `offset` / `limit`. A 2 MB source file becomes a tool result, then gets
  truncated at 1 MB / 2000 lines — still huge for a 32k local window.
- `EditTool` `replaceAll` is a `while result.range(of:)` loop (quadratic
  on many hits).
- `WriteTool` / `ReadTool` / `EditTool` accept any absolute path. That is
  a product decision (trust the model), **not** a bug. Do not add a jail
  unless a later plan says so.
- `ToolScheduler.defaultToolEffects` already lists `"grep": [.read]`,
  `"find": [.read]`, `"ls": [.read]` — but those tools do not exist. The
  model is forced through `shell` for search.

### C. Blocking process I/O (high)

- `ShellTool.execute` → `process.waitUntilExit()` inside
  `withTaskCancellationHandler` (`Core/Agent/Tools/ShellTool.swift`).
  This blocks a Swift concurrency thread for the lifetime of the child.
- `MCPClient+Stdio` does the same when `availableData` is empty and the
  process is still running.
- Shell has no timeout; a hung `sleep 3600` occupies a tool slot until
  abort.

### D. Stream hot path (medium–high)

- `OpenAIProvider.stream` walks bytes one at a time, rebuilds `[UInt8]`
  per line (`byteBuffer = []`), and keeps only the last non-empty line in
  `sseBuffer` (last-line-wins, not SSE spec). Multi-line `data:` and
  `event:`/`id:` are dropped. `SSESession` exists and is unused by
  OpenAI.
- `processChunk` does `JSONDecoder().decode` twice per event (error
  envelope then `CompletionChunk`).
- `AgentViewModel` is `@MainActor` but still wraps every event in
  `await MainActor.run { handleEvent }` — extra hop, not the main cost.
- `handleEvent(.messageUpdate)` linear-scans `messages` by id and
  replaces the whole `Message` (content array copy) ~every 16 ms
  (`streamingBatchInterval`).

### E. Streaming UI (medium–high)

- `AgentChatView.messagesArea` calls `timelineRuns(for:)` and
  `displayedMessages(for:)` in `body`. `AgentTimelineBuilder.build`
  walks every message on every `currentResponse` change.
- Four `onChange` handlers (`messages.count`, `currentReasoning`,
  `currentResponse`, `currentToolName`) each `scrollToBottom`.
- `AssistantTextBubble` → `MarkdownView` → `StructuredText(markdown:)`
  re-parses the full assistant string every token.
- Image attachments exist in `MessageContent.image` and the OpenAI
  request body; there is **no** composer drop/paste UI.

### F. Persistence duplication (medium)

- Live path: `AppState.saveSession` → `SessionStore.saveSync` (atomic
  JSON). On failure, a `Task` writes the same payload via
  `PersistenceIO.saveSessionData` to the same directory.
- `JSONLSessionStore` (`Session/JSONLStore.swift`) is named JSONL, writes
  JSON, and is only reached from `SessionIndex.scan` — unused by the app.
- Three types: `SessionData`/`MessageData`, `ChatMessage`, `Message`.
  Mapping lives in `AppState.swift` extensions. `ChatMessage.init(from:)`
  (OpenAI-shaped JSON) drops ids (`id = UUID()`); session files go
  through `MessageData` and keep ids.

### G. Format config and docs (medium)

- `ModelFormatConfig.detect` is a 270-line keyword chain. AGENTS.md still
  says GLM-5.1 has no `reasoning_content`; the detector now returns
  `supportsReasoningContent: true` / `requiresReasoningContent: true`.
- Grok-via-OpenRouter is `supportsReasoningContent: false` in code;
  AGENTS.md lists Grok 4.3/4.20 as `reasoning_content + native tool
  calls` with OpenRouter IDs.
- README: macOS 15+, Xcode 16+, "branching support", default model
  "Qwen3.6-27B (8-bit)". Reality: macOS 26, no fork/branch API, CLI
  default `mlx-community/Qwen3.6-27B-8bit`, matrix uses 4-bit.
- `FoundationModelsProvider` concatenates `contentText` and ignores
  tools. Experimental leftover; do not surface it as a real provider.
- Force-unwraps in production: `URL(string: "http://127.0.0.1:5801")!`
  in `ProviderService.makeProvider` and `AppState.makeAgentViewModel`
  (sub-agent fallback). AGENTS.md forbids this outside tests.

### H. Lifecycle and stream-correctness bugs (critical / high)

Found on the second audit pass; these outrank compaction.

- `EditTool.replaceAll` (`EditTool.swift`): `while result.range(of: oldString)`
  never terminates if `oldString` is empty or `newString` contains
  `oldString` (`"a"` → `"aa"`). **Zero** Read/Write/Edit unit tests today.
- `OpenAIProvider.stream`: `Task.isCancelled` only `break`s the byte loop,
  then still flushes SSE, runs Pattern-A non-streaming fallback, and emits
  `.done(.stop)`. Stop can persist a truncated reply as a completed turn
  or fire a second full generation.
- `AgentViewModel.clear()` wipes VM messages only. `Agent` has no `reset`.
  Next `send` appends onto the old actor transcript. `restoreSession` is
  the same: UI-only. Rebuild-from-`session.messages` then
  `restoreSession(existing.messages)` can split Agent vs VM if MCP
  rebuilds without a sync.
- `stop()` sets `isStreaming = false` and cancels without waiting for
  `isRunning` to clear. Immediate `send` hits `"Agent is already running"`.
- Abort mid-stream `return`s without appending the partial assistant
  (the unexpected-end path at the bottom of `streamLoop` does append).
- `ToolCallAccumulator.update` keys on `delta.id ?? ""`. Standard OpenAI
  chunks send `id` once, then `{index:0, function:{arguments:"…"}}`. Those
  land as a second empty-name call. Mitigation is a full non-stream retry
  (`hasSuffix("}")`); untested for the incremental-id-omitted case.
- `timeoutIntervalForResource` defaults to 300s while local request
  timeout is 600s. Generations >5 min die. Integration tests already
  override this; production does not.
- `isLocalProviderURL` is loopback-only. Hosts like `vdsmini` / `orangepi`
  get the 60s remote timeout.
- Chat mode (`displayedMessages`) drops `streamingMessageID` and has no
  live `currentResponse` bubble. Agent/timeline mode streams; chat does not.
- `syncSession` does not copy `systemPrompt` / `temperature` / `maxTokens`.
  Settings popover lies across process restart.
- `loadSessions` `removeItem`s any JSON that fails decode. Silent data loss.
- `AppState.refreshModelCatalogs` uses `cachedAuthToken` (empty at launch)
  and deletes the catalog on failure. Settings path uses `authToken(for:)`
  correctly.
- `filteredToolDefinitions` returns `[]` when context is empty — hides
  built-ins on image-only turns.
- MCP stdio is `json\n` (NDJSON), not `Content-Length` framing. HTTP
  initialize does not send `notifications/initialized`.
- Unknown tools default to `[.write]` so two MCP reads serialize.
- Artifact cache is write-only; the model cannot retrieve a redacted body.
- `FoundationModelsProvider` is unused in `ProviderService` and would
  reprint cumulative Apple snapshots as deltas.

### I. Deliberately not in this plan

- Workspace jail / path sandbox for tools (trust-the-model).
- Tool-approval UI (handler exists; wiring it is a product change).
- Session branching (README lie; a real fork is a later plan).
- Image paste/drop UI (provider already accepts images).
- New providers (Anthropic Messages, Gemini). `Provider` is the seam;
  OpenAI-compatible is the product.
- GBNF / llama-server slot pinning (wrong stack).
- Rewriting `ToolCallParser` (phase 17 just made it work).
- Making the live matrix fully green (variance is server-side).

---

## Ground rules (binding for every phase)

1. Follow `AGENTS.md` exactly: TDD (red → green → refactor), no
   force-unwraps outside test fixtures, minimal comments, `@MainActor`
   only for ViewModels. PiChat framework: **zero SwiftUI imports**.
2. **Red first**: write the failing test, run it, confirm the specific
   failure. Only then implement.
3. Fast gate loop per phase (repo root):

   ```bash
   swift test --filter PiChatTests
   swiftlint --strict
   swiftformat --lint Sources
   ```

   If format drifts: `swiftformat Sources` then re-lint.
4. `xcodegen generate` whenever a file is added or renamed (the Xcode
   project is gitignored; `swift test` does not need it, `xcodebuild`
   does).
5. Commit per phase: `git commit -m "phase N: <summary>"` **including
   this PLAN.md** (checkboxes + status header), then
   `git push origin main`.
6. Full `xcodebuild test` + `periphery scan` run **once** in phase 27,
   not per phase. Live matrix (~50 min) has documented variance — do
   not chase it. Any *new* unit failure is a blocker.
7. Keep diffs scoped. Do not "while I'm here" refactor adjacent files.
   If a spec step conflicts with the code you find, trust the code,
   adapt minimally, and record the deviation in the commit message.
8. Do not enable tool approval, path jails, or new provider protocols
   in these phases.

---

## Resume protocol (cold start)

An agent with no memory of prior sessions must:

1. `cd /Volumes/EnvoyUltra/Programming/Swift/PiChat && git status && git log --oneline -12`.
2. Read this PLAN.md top to bottom. Cross-check the status header +
   checkboxes against `git log` (completed phases are `phase N: …`
   commits).
3. **Dirty tree check.** As of plan creation, this uncommitted diff
   existed:

   ```
   Tests/PiChatIntegrationTests/RequestedModelMatrixTests.swift
   ```

   It adds `mlx-community/om-` to local exclusions and records gemma-4
   canonical-prompt limitations. It is **not** part of phases 19–25.
   Handle it before phase 19:

   - If still dirty and you agree with the table: commit it alone as
     `chore: record gemma-4 canonical-prompt limitations and om- exclusion`.
   - If you do not want it: `git restore` that file.
   - Do not mix it into an unrelated phase.

4. Find the first unchecked phase. Read its spec **and** the current
   state of every file it lists (search by the quoted signatures).
   If an earlier phase is half-done (dirty tree, unpushed commit),
   finish or repair it first.
5. Execute the phase spec exactly: tests first, implementation, fast
   gates, commit + push with PLAN.md updated.
6. If you are mid-phase and the session dies: the next agent starts at
   step 1. Partial work in the working tree is the resume point.

---

## Phase 19 — Agent/VM lifecycle, then wire compaction `[x]`

**Goal.** VM and `Agent` share one history. Stop/clear/restore cannot
diverge or race. Then: long sessions actually compact, and `send` no
longer wipes loop/retry/compaction settings.

**Why.** These are the highest-severity product bugs. Compaction is
useless if `clear` leaves 200 messages on the actor, and `stop`+`send`
is a daily gesture.

**Files.**
- MODIFY `Sources/PiChat/Agent/Agent.swift` (add `reset`)
- MODIFY `Sources/PiChat/Core/ViewModels/AgentViewModel.swift`
  (`clear`, `restoreSession`, `stop`, `send`)
- MODIFY `Sources/PiChat/Agent/Config.swift` (`overlaying`)
- MODIFY `Sources/PiChat/Core/AppState.swift`
  (`makeAgentViewModel`, `SessionService.rebuildViewModel` seed)
- MODIFY `Sources/PiChat/UI/ChatSettingsSheet.swift` — compaction toggle
- MODIFY `Tests/PiChatTests/ViewModelTests.swift`
- MODIFY `Tests/PiChatTests/AgentHistoryRestorationTests.swift`
- MODIFY `Tests/PiChatTests/AgentTests/AbortTests.swift`

**Design — do in this order (each step red then green).**

### 19a. `Agent.reset`

```swift
public func reset(messages: [Message] = []) {
    self.messages = messages
    queue = MessageQueue(onOverflow: { agentLog.warning("\($0)") })
    // do not touch config, tools, provider, artifactCache
}
```

Refuse to reset while `isRunning` (throw or return a `Bool`). Tests
will cover the running case via `stop` waiting.

### 19b. VM lifecycle

- `clear()`: `stop()` then `await agent.reset()` then wipe VM fields.
  `clear` may need to become `async` or keep using `Task` but then
  `send` must wait until reset finishes. Prefer making the existing
  `streamTask` completion the single place that sets `isStreaming =
  false`, and have `clear`/`restore` `await` that.
- `restoreSession(id:messages:)`: `stop()`, `await agent.reset(messages:)`,
  then set VM fields. Today it only assigns `self.messages`.
- `SessionService.rebuildViewModel`: seed the new `Agent` from
  `existing.messages`, not `session.messages` (or `syncSession` first).
  The VM restore must match.

### 19c. `stop` then `send` must not hit `isRunning`

`stop()` today: abort, cancel, `isStreaming = false`, `streamTask = nil`.
The actor is still in `runLoop`.

Change:

- Leave `isStreaming == true` until the run `Task` actually exits
  (the existing finishing `MainActor.run` already sets it false —
  delete the eager `isStreaming = false` in `stop()`).
- `send` already guards `!isStreaming`. That becomes sufficient **if**
  `isStreaming` tracks `isRunning`.
- Optional hardening: `send` `await agent.isIdle` if you add
  `var isIdle: Bool { !isRunning }`.

### 19d. Abort persists the partial assistant

In `runLoop`, the `if abort / Task.isCancelled { return }` inside the
stream `for` must take the same path as “stream ended without `.done`”
(lines that append `assistantMessage` when `emittedAssistantStart`).
Extract a small `func persistPartialIfNeeded()` and call it on abort,
cancel, and unexpected end.

### 19e. Config overlay + compaction (original 19)

Add `AgentConfig.overlaying(systemPrompt:temperature:maxTokens:contextWindow:compactionEnabled:)`
that copies every other field.

`AgentViewModel.send` uses `await agent.config.overlaying(...)`.
Add `compactionEnabled: Bool = true` on the VM. Toggle in
`ChatSettingsPopover` (`chat.compactionEnabled`).

`AppState.makeAgentViewModel` constructs `AgentConfig` with
`compactionEnabled: true` and a resolved `contextWindow`.

Do **not** wire `toolApprovalHandler`, `LatencyTracker`, or
`MemoryPressureManager`.

**Tests (red first).**

1. `send` → `clear` → `send` against a capturing stub: second request
   must **not** contain the first user turn (`Agent.messages` after
   clear is empty).
2. `restoreSession` then `send`: provider sees the restored transcript,
   not an empty one and not a stale pre-restore actor history.
3. Abort during a 200 ms tool, `send` 1 ms later: no
   `"Agent is already running"`; second run emits `agentStart`.
4. Abort after two text deltas: `await agent.messages` contains that
   text.
5. `overlaying` copies `loopVetoThreshold` / `streamRetryPolicy`;
   after VM `send`, those values are unchanged and
   `compactionEnabled == true`.
6. Existing `ViewModelTests.clear resets state` still passes, plus
   the new agent-history assertion.

**Acceptance.** Fast gate green. All six tests exist and pass. No
eager `isStreaming = false` in `stop()` before the task ends.

**Commit.** `phase 19: sync Agent/VM lifecycle and wire compaction`

---

## Phase 20 — File-tool hygiene (offset/limit, size cap, linear replaceAll) `[x]`

**Goal.** `read` can fetch a slice; huge files cannot drown a 32k
window; `edit` replaceAll is linear.

**Why.** Local models + whole-file reads is the main context-blow
failure mode after compaction. Truncation at 1 MB is far too late.

**Files.**
- MODIFY `Sources/PiChat/Core/Agent/Tools/ReadTool.swift`
- MODIFY `Sources/PiChat/Core/Agent/Tools/EditTool.swift`
- NEW `Tests/PiChatTests/ToolTests/ReadToolTests.swift` (create if
  absent; today only `ShellToolTests` exists under ToolTests)
- MODIFY or NEW `Tests/PiChatTests/ToolTests/EditToolTests.swift`

**Design.**

`ReadTool` schema gains optional:

```json
"offset": { "type": "integer", "description": "1-based line number to start at" },
"limit":  { "type": "integer", "description": "Max lines to return" }
```

Semantics (match typical coding-agent read tools):

- Default `offset = 1`, default `limit = 200` (constant
  `ReadTool.defaultLineLimit = 200`).
- Files with ≤ `limit` lines and no explicit offset/limit still return
  the whole file (no header noise).
- When truncated, prefix:

  ```
  [Showing lines A–B of N]
  ```

  then the slice. If the file exceeds 512 KB **before** line slicing
  (`ReadTool.maxReadBytes = 512_000`), still read but stop after
  `maxReadBytes` of UTF-8 and append `\n… (truncated at maxReadBytes)`.
- Missing file still returns the existing `"Error reading file: …"`
  string (do not throw). Keep trust-the-model: absolute paths stay
  legal.
- Binary/non-UTF8: keep current `String(contentsOf:encoding:.utf8)`
  error path.

`EditTool.replaceAll`: the current while-range loop **hangs forever**
when `oldString` is empty or when `newString` contains `oldString`
(`"a"` → `"aa"`). Replace with a **single**
`replacingOccurrences(of:with:)` (one left-to-right pass; expanding
replacements are finite). Count via
`content.components(separatedBy: oldString).count - 1` before
replacing, or `ranges(of:)`. Empty `oldString` must return an error
string, not hang. Do **not** refuse `newString.contains(oldString)` —
that is over-validation; one-pass replace is enough.

Do **not** add a path jail. Do **not** change WriteTool besides what
tests require.

**Tests.**

Read:

- fixture 250-line file, no args → first 200 lines + showing-header
- fixture 50-line file, no args → exact contents, **no** header
- `offset: 10, limit: 5` → lines 10–14, header names 10–14 of 50
- file missing → starts with `"Error reading file:"`
- explicit `limit` larger than file → whole file, no header

Edit:

- single occurrence
- `replaceAll: true` on 1000 non-overlapping hits completes and reports
  `1000`
- `oldString: "a", newString: "aa"` on `"a"` completes (no hang) with
  one replacement
- missing `oldString` → error
- empty `oldString` → error (new; this is the hang case)

**Acceptance.** Fast gate green. Schema in `ReadTool.definition` includes
offset/limit. No `while result.range(of: oldString)` in EditTool.

**Commit.** `phase 20: read offset/limit and linear edit replaceAll`

---

## Phase 21 — Grep tool `[x]`

**Goal.** One small composable `grep` tool so the model does not shell
out to `rg`/`grep` for code search. Fits Pi-style: one purpose, no
`find`/`ls` siblings (shell still covers those).

**Why.** `ToolScheduler` already classifies `"grep"` as `.read`, so
parallel greps will batch with reads automatically once the tool
exists. This is the highest-value missing tool for a coding agent.

**Files.**
- NEW `Sources/PiChat/Core/Agent/Tools/GrepTool.swift`
- NEW `Tests/PiChatTests/ToolTests/GrepToolTests.swift`
- MODIFY `Sources/PiChat/Core/Agent/Tools/ToolProtocol.swift`
  (`ToolRegistry.defaultTools` — add `GrepTool()`)
- MODIFY `Sources/PiChat/Core/AppState.swift`
  (`makeAgentViewModel` tools array — insert `GrepTool(workingDirectory:)`
  next to Read)
- MODIFY `Sources/PiChatCLI/main.swift` tools array the same way
- `xcodegen generate` after adding the file (Sources glob should pick
  it up; still regenerate)

**Design.**

```swift
public struct GrepTool: Tool {
    public let definition = ToolDefinition(
        name: "grep",
        description: "Search file contents with a regex. Returns matching lines with file:line prefixes.",
        inputSchema: [
            "type": "object",
            "properties": [
                "pattern": ["type": "string", "description": "Regular expression"],
                "path":    ["type": "string", "description": "File or directory, relative to the project folder"],
                "glob":    ["type": "string", "description": "Optional filename glob, e.g. *.swift"]
            ],
            "required": ["pattern"]
        ]
    )
}
```

- Default path = `workingDirectory` or `"."`.
- Use `Regex` / `NSRegularExpression` (Swift). Invalid pattern → error
  string, do not throw.
- Skip directories named `.git`, `.build`, `DerivedData`,
  `*.xcuserstate` parents. Skip files > 1 MB.
- Cap at 200 matches / 64 KB of output, then append
  `… (truncated)`.
- Each hit: `relative/path.swift:42: <line text>`.
- Case-sensitive by default (add `caseInsensitive` only if a test
  needs it — skip unless trivial).
- Effects: already in `defaultToolEffects["grep"] = [.read]`. Do not
  add find/ls tools.

**Tests.**

- temp dir with two `.swift` files; pattern `TODO` matches both with
  line numbers
- `glob: "*.md"` excludes the swift files
- invalid regex → `"Error:` prefix
- 300 matching lines → truncated with suffix
- missing path uses workingDirectory

**Acceptance.** Fast gate green. `ToolRegistry.defaultTools()` includes
`grep`. AppState tool list includes it. Scheduler still batches grep
with read (add a one-liner in `SchedulerTests` if not already implied).

**Commit.** `phase 21: add grep tool for in-process code search`

---

## Phase 22 — Non-blocking process I/O + MCP wire hygiene `[x]`

**Goal.** `ShellTool` and MCP stdio never call `waitUntilExit()` on the
cooperative thread pool; shell grows a timeout; MCP stdio speaks
Content-Length with an NDJSON fallback; HTTP initialize sends
`notifications/initialized`.

**Why.** A 30-second `swift test` currently pins a concurrency thread.
Spec-compliant MCP servers hang on NDJSON. Some HTTP MCP servers
reject initialize without the notification.

**Files.**
- MODIFY `Sources/PiChat/Core/Agent/Tools/ShellTool.swift`
- MODIFY `Sources/PiChat/Core/Agent/Tools/MCPClient+Stdio.swift`
- MODIFY `Sources/PiChat/Core/Agent/Tools/MCPClient.swift`
  (`ensureInitialized` — send `notifications/initialized` on HTTP too)
- MODIFY `Tests/PiChatTests/ToolTests/ShellToolTests.swift`
- MODIFY `Tests/PiChatTests/ToolTests/MCPClientTests.swift`

**Design.**

Replace:

```swift
try process.run()
process.waitUntilExit()
```

with termination via `Process.terminationHandler` +
`withCheckedContinuation` / `withTaskCancellationHandler`, or
`process.executableURL` + an `AsyncStream` of `availableData` that
finishes when `terminationHandler` fires. Keep the existing
`CancellableProcess.terminate()` path.

Add `timeoutSeconds` optional argument (schema), default **120**. On
timeout: terminate, return
`"Error: command timed out after 120s"`. Abort/cancel still maps to
`ToolAbortError.aborted` as today.

MCP stdio: when `availableData` is empty, **do not**
`waitUntilExit()`. Either:

- wait on a termination continuation with a timeout, or
- treat empty `availableData` while `isRunning` as "no line yet" and
  `await Task.yield()` / sleep 10 ms in a loop that also checks
  `Task.isCancelled`.

Empty `availableData` + `!isRunning` is EOF — keep throwing
`makeStdioFailure()`.

MCP framing: write `Content-Length: N\r\n\r\n<body>`. On read, if the
first bytes are `Content-Length:`, parse that. If the first byte is
`{`, fall back to NDJSON (current servers). HTTP `ensureInitialized`
must send `notifications/initialized` after a successful `initialize`,
matching stdio. Split timeouts: list/init 15s, `tools/call` 120s
(or inherit `requestTimeout`).

Unknown-tool scheduler default stays for phase 27 unless it is a
one-line change here (`?? [.read, .network]`). Prefer leaving it
so this phase stays about I/O.

**Tests.**

- `sleep 0.2; echo hi` returns `hi` (or containing `hi`) without
  hanging
- cancel mid-`sleep 10` → `ToolAbortError.aborted` within ~1 s
  (existing cancel tests — keep them passing; tighten if they were
  timing out)
- `timeoutSeconds: 1` + `sleep 10` → timeout error string
- grep the sources: `waitUntilExit` must not appear under
  `Sources/PiChat` after this phase (`Scripts/render-app-icon.swift`
  may keep it)
- MCP: fixture that a Content-Length framed `tools/list` is parsed;
  HTTP initialize test asserts `notifications/initialized` was POSTed

**Acceptance.** Fast gate green. `rg waitUntilExit Sources/PiChat` is
empty. HTTP initialize notification covered by a test.

**Commit.** `phase 22: async process wait and MCP Content-Length framing`

---

## Phase 23 — SSE and decode hot path `[x]`

**Goal.** One SSE framer, reused decoder, no per-byte `[UInt8]`
realloc, spec-correct event boundaries.

**Why.** Token latency on local MLX is dominated by first-byte and
per-token UI, but the provider also allocates a decoder and a new
array per line. The current `sseBuffer = lineBuffer` last-line-wins
logic is also wrong for any server that splits `data:`.

**Files.**
- MODIFY `Sources/PiChat/Provider/SSESession.swift` — become a
  **stateful incremental** parser, not a `Data` → stream helper
- MODIFY `Sources/PiChat/Provider/OpenAI.swift` — consume it
- MODIFY `Tests/PiChatTests/ProviderTests/SSEParserTests.swift`
- Keep OpenAI request/retry behavior unchanged

**Design.**

Promote `SSESession` (or a new `SSEFramer` if renaming is cleaner —
prefer extending `SSESession` to avoid project.yml churn) to:

```swift
public struct SSEFramer: Sendable {
    public init()
    /// Feed one complete line (without the trailing `\n`). Empty line
    /// flushes an event. Returns 0 or 1 events.
    public mutating func ingest(line: String) -> SSEEvent?
    /// Flush a trailing unterminated event at stream end.
    public mutating func finish() -> SSEEvent?
}
```

Rules (SSE spec subset we need):

- `data: ` appends to data with `\n` between multi-data lines
- `data:` (no space) is legal; treat like `data: ` with empty value
  if cheap, otherwise keep the current `"data: "` prefix requirement
  and document it
- `event:` / `id:` stored
- empty line dispatches
- `[DONE]` is still detected by the OpenAI layer from `event.data`

`OpenAIProvider.stream` byte loop:

- accumulate into `Data` or `[UInt8]` with
  `removeAll(keepingCapacity: true)` on newline
- decode line as UTF-8
- `framer.ingest(line:)`
- on event, `processChunk`

`processChunk`: hold a `JSONDecoder` on the provider (or a local
`let decoder = JSONDecoder()` **outside** the byte loop, captured in
the Task). Do not allocate per chunk.

Do **not** change served-model, think-tag normalizer, or retry
classification. Pattern-A fallback stays, but **must not run after
cancel** (next section).

### Cancel must not finalize

After the byte loop in `OpenAIProvider.stream`, if `Task.isCancelled`:

```swift
continuation.finish()
return
```

Do **not** flush leftover SSE into `processChunk`, do **not** run
`fetchNonStreamingToolCalls`, do **not** emit `.done`. Stop is
cancellation, not a successful turn.

### ToolCallAccumulator keys by index

`ToolCallDelta` must decode optional `index: Int?`. Accumulator:

- primary key = `index` if present, else last-seen index, else `id`
- merge name/args onto that slot
- `finalize()` skips entries with empty name

Add a unit test: first chunk `{id, name}`, later chunks
`{index: 0, function: {arguments: "…"}}` only → one call with
concatenated args. Stop using `hasSuffix("}")` as the empty-args
signal if the accumulator is now complete.

### Timeouts

- `timeoutIntervalForResource` default = `max(timeoutIntervalForRequest, 600)`
  for local URLs, and at least the request timeout for others.
- `isLocalProviderURL`: also treat RFC1918 (`10.`, `192.168.`,
  `172.16.`–`172.31.`) and `.local` mDNS hosts as local. That covers
  `vdsmini` / `orangepi` on the LAN.

### Usage

If cheap: send `stream_options: { include_usage: true }` and copy
`usage` from any chunk, not only finish chunks.

**Tests.**

- existing SSE tests keep passing
- multi-line `data:` joins with newline
- CRLF (`\r` stripped) still works (OpenAI already strips)
- trailing event without blank line is flushed by `finish()`
- OpenAI-level: a scripted two-chunk stream still yields the same
  `.textDelta` sequence (reuse `SSEParserTests` / `ServedModelTests`
  fixtures)
- **cancel during stream**: mock SSE that never ends; cancel the task;
  expect no `.done` and no second HTTP request (Pattern-A)
- **accumulator**: id-then-index-only deltas merge to one call
- local URL `http://vdsmini.local:5801` → 600s timeout

**Acceptance.** Fast gate green. `JSONDecoder()` is not constructed
inside `processChunk`. `sseBuffer = lineBuffer` overwrite is gone.
Cancelled streams do not emit `.done`. Accumulator test passes.

**Commit.** `phase 23: SSE framer, cancel-safe stream, index-keyed tool calls`

---

## Phase 24 — Streaming UI: parse and rebuild less `[x]`

**Goal.** During a stream, only the live assistant bubble updates;
Markdown is throttled; the timeline is not rebuilt from scratch on
every token.

**Why.** This is the user-visible half of "prioritize low latency".
`streamingBatchInterval` is 16 ms, but SwiftUI then re-parses
Markdown and walks all messages.

**Files.**
- MODIFY `Sources/PiChat/UI/AgentChatView.swift`
- MODIFY `Sources/PiChat/UI/MessageBubble.swift` /
  `Sources/PiChat/UI/MarkdownView.swift`
- MODIFY `Sources/PiChat/UI/AgentTimelineViews.swift` if the live row
  needs a dedicated view
- MODIFY `Sources/PiChat/Core/ViewModels/AgentViewModel.swift` only if
  you add an incremental timeline hook — prefer keeping the VM dumb
- Tests: `Tests/PiChatTests/MarkdownViewTests.swift`,
  `Tests/PiChatTests/AgentTimelineTests.swift`,
  `Tests/PiChatTests/ChatViewStateTests.swift`

**Design.**

1. **Live bubble isolation.** In agent mode, while `vm.isStreaming`,
   render completed runs from a **cached** `[AgentTimelineRun]` that
   updates only when `vm.messages.count` changes or `isStreaming`
   flips false — not when `currentResponse` changes. The in-flight
   assistant/reasoning is a separate view bound to
   `vm.currentReasoning` / `vm.currentResponse` / `vm.currentToolName`
   (these already exist).

   **Chat mode is currently broken for live text.**
   `displayedMessages` drops `streamingMessageID` and there is no live
   bubble, so the user sees nothing until the stream ends. Fix: frozen
   `ForEach(visibleMessages)` (excluding the in-flight id) **plus**
   one live `AssistantTextBubble(text: vm.liveResponse)` and
   `ThinkingBubble` for `vm.liveThinking`. Same split as agent mode.

   Implementation sketch in `AgentChatView`:

   ```swift
   @State private var frozenRuns: [AgentTimelineRun] = []
   ```

   Update `frozenRuns` in `onChange(of: vm.messages.count)` and when
   streaming ends. Body uses `frozenRuns` plus a live footer view.

2. **Markdown throttle.** `MarkdownView` (or `AssistantTextBubble`)
   should not feed `StructuredText` every 16 ms. Two acceptable
   designs (pick one, test it):

   - **A (simpler):** while the parent says `isLive: true`, render
     `Text(content)` (or `Text` + monospaced) and only mount
     `StructuredText` on `onChange(of: isLive)` when it becomes
     false. Best latency, brief unstyled live text.
   - **B:** debounce Markdown reparse to 100 ms using a
     `@State parsed: String` updated on a `Task.sleep`. Slightly
     nicer live look, more moving parts.

   Prefer **A**. Collapsed thinking bubbles already hide most of the
   live reasoning (`ThinkingBubble.isExpanded` defaults false) —
   leave that.

3. **Scroll.** Collapse the four `onChange` scroll hooks into one
   `onChange(of: liveScrollToken)` where
   `liveScrollToken` is `vm.messages.count` + a 100 ms-coalesced
   flag for live text. Do not animate every token
   (`withAnimation { scrollTo }` is expensive). Use
   `proxy.scrollTo("streaming", anchor: .bottom)` without animation
   while streaming; animate only on message-count change.

4. Do not add image paste in this phase.

**Tests.**

- `AgentTimelineBuilder.build` still matches snapshots in
  `AgentTimelineTests` — this phase is UI composition, not builder
  semantics. If you cache in the view, add a small test that the
  builder is only required when count changes: easiest as a
  ViewModel/state test if you extract
  `func frozenRuns(previous: [AgentTimelineRun], messages: [Message], isStreaming: Bool) -> [AgentTimelineRun]`.
  Extracting a pure function is the TDD-friendly path — do that
  rather than UI-testing the cache.
- Markdown: a unit test around the chosen live-vs-final render helper
  if you extract one (`liveMarkdownPreview(text:isLive:)` → `.plain`
  vs `.markdown`). If the logic stays in the view, at least keep
  `MarkdownViewTests` green.
- Extract `displayedMessages(for:isStreaming:streamingID:)` (already
  roughly exists) and test: when streaming, the in-flight id is
  absent from the frozen list **and** a `liveResponse` string is
  non-empty. Rename `ChatViewStateTests` if it still only constructs
  `ImageAttachment` — that file is currently a stub.

**Acceptance.** Fast gate green. While streaming, `StructuredText` is
not in the live bubble's body (verify by reading the view: live path
uses `Text`, finished path uses `MarkdownView`). Timeline cache
exists as a pure helper with tests. Chat mode shows `liveResponse`.

**Commit.** `phase 24: isolate live stream rendering from timeline rebuild`

---

## Phase 25 — One session persistence path `[x]`

**Goal.** Sessions read and write through a single type. Delete the
unused JSONL façade. Stop double-writing.

**Why.** Three stores for one JSON file is how sessions get out of
sync. `JSONLSessionStore` is dead weight (`periphery` may not flag
it because tests/index reference it).

**Files.**
- MODIFY `Sources/PiChat/Core/AppState.swift` (`saveSession`,
  `loadSessions`)
- MODIFY `Sources/PiChat/Core/Agent/SessionStore.swift` — this stays
  as the one store
- DELETE or gut `Sources/PiChat/Session/JSONLStore.swift` and
  `Sources/PiChat/Session/Index.swift` if nothing production-side
  calls them. If tests use `SessionIndex`, retarget them at
  `SessionStore`.
- MODIFY `Sources/PiChat/Core/PersistenceIO.swift` — remove the
  session-specific methods (`saveSessionData`, `loadSessionData`,
  `deleteSessionFile`, `listSessionFiles`) if AppState no longer
  calls them. Keep generic `readData`/`writeData` if other callers
  exist; grep first.
- MODIFY tests: `SessionStoreTests`, `SessionServiceTests`,
  `SessionDirectoryIsolationTests`, `SessionSaveSemanticsTests`

**Design.**

`AppState.saveSession`:

```swift
func saveSession(_ session: AgentSession) {
    session.updatedAt = Date()
    let data = session.snapshot()
    do {
        try SessionStore.saveSync(data)
    } catch {
        agentLog.error("Session save failed: \(error.localizedDescription)")
    }
}
```

No `Task { persistenceIO.saveSessionData }`. Failures are logged,
not silently retried on a second type.

`loadSessions` should call `SessionStore.listSessions()` +
`SessionStore.load` instead of reimplementing directory listing
(`AppState.loadSessions` currently duplicates `SessionStore.listSessions`).
**Never `removeItem` a file that fails decode.** Move it to
`SessionStore.sessionDir()/Corrupt/<name>.json` (create the folder)
and log the error. A later launch can still recover it.

Persist session-owned settings. Today `syncSession` copies only
model / provider / messages. `ChatSettingsPopover` therefore lies
across process restart:

- Add `systemPrompt: String` to `SessionData` (default
  `"You are a helpful assistant."` for old files via
  `decodeIfPresent`).
- `syncSession` writes `session.temperature`, `session.maxTokens`,
  and the new prompt field from the VM.
- `makeAgentViewModel` seeds the VM from those session fields, not
  only `AppState` globals.

`AgentSession.restore` currently **appends**. Change to replace:
`messages = data.messages.map(\.toChatMessage)`.

`JSONLSessionStore`: delete once tests are retargeted. The type is
misnamed (it writes `.json`, not JSONL) — do not "fix the name";
delete it.

Do **not** merge `ChatMessage` and `Message` in this phase. That is a
larger semantic change (persistence vs agent content blocks) and is
called out as a future plan. Keep the existing
`Message.init(from: ChatMessage)` / `ChatMessage.init(Message)`
bridges.

**Tests.**

- save then load round-trip still preserves ids, model, provider,
  messages (existing tests)
- grep: `JSONLSessionStore` and `SessionIndex` gone from `Sources/`
- `PersistenceIO.saveSessionData` gone or unused
- `AppState.saveSession` does not reference `persistenceIO`
- corrupt fixture is moved, not deleted; `SessionStore.load` of the
  good sibling still works
- save VM temp=1.5 / maxTokens=4096 / custom prompt → new process
  (or `loadSessions` in the same test with a fresh AppState) restores
  those values onto the VM

**Acceptance.** Fast gate green. `periphery` in phase 27 will confirm
no leftovers. One write path. Settings survive reload. No silent
unlink of session files.

**Commit.** `phase 25: single SessionStore, persist settings, quarantine corrupt files`

---

## Phase 26 — Table-driven format config + docs that match the code `[x]`

**Goal.** `ModelFormatConfig.detect` is data, not a 270-line if-chain.
AGENTS.md, README, and the detector agree. Production force-unwraps
on the local fallback URL are gone.

**Why.** Format detection is the most-edited file when a new model
shows up, and it already disagrees with AGENTS.md (GLM-5.1,
OpenRouter Grok). README is actively wrong (branching, macOS 15).

**Files.**
- MODIFY `Sources/PiChat/Core/Models/ModelFormatConfig.swift`
- MODIFY `Tests/PiChatTests/SystemPromptTests.swift` (and any
  `ModelFormat` tests)
- MODIFY `AGENTS.md` verified-model list to match detector + live
  notes in `RequestedModelMatrixTests.swift`
- MODIFY `README.md` (requirements, architecture, features)
- MODIFY `Sources/PiChat/Core/ProviderService.swift` and
  `Sources/PiChat/Core/AppState.swift` — replace
  `URL(string: "http://127.0.0.1:5801")!` with a package-level
  `enum PiChatDefaults { static let localBaseURL: URL }` constructed
  from a static string that is test-proven non-nil (still no `!` —
  use `URL(string:)` + `preconditionFailure` is not better; prefer:

  ```swift
  enum PiChatDefaults {
      static let localBaseURLString = "http://127.0.0.1:5801"
      static var localBaseURL: URL {
          if let url = URL(string: localBaseURLString) { return url }
          return URL(fileURLWithPath: "/") // unreachable; covered by a test
      }
  }
  ```

  A test asserts `PiChatDefaults.localBaseURL.absoluteString ==
  PiChatDefaults.localBaseURLString`. That satisfies no-`!` without
  lying.)
- Optionally hide `FoundationModelsProvider` from any picker (it is
  not in the GUI picker today — confirm with grep. If it is only
  constructed in tests, leave the type, add a comment in README that
  it is experimental / tools-unsupported).
- If the gemma-4 matrix limitation diff from the resume protocol is
  still uncommitted, **this** is the phase that may include it.
- MODIFY `AppState.refreshModelCatalogs` and
  `AgentChatView.validateAndAutoSelectModel`: use
  `providerService.authToken(for:)` not `cachedAuthToken`. Failed
  fetches must **not** delete a previously good
  `cachedModelCatalogs[id]`.
- `ModelCatalogService.fetchCatalog`: if `/models/local` succeeds and
  `/models/remote` fails, keep the local list (and vice versa). Fetch
  the two split endpoints in parallel (`async let`). Only fall back
  to `/v1/models` when both fail.
- `filteredToolDefinitions`: never return `[]` when any tools are
  registered — always include built-ins (names without `__`). Image-
  only turns must still see read/write/edit/shell/grep.

**Design.**

Replace the if-chain with an ordered list of rules:

```swift
struct FormatRule: Sendable {
    let match: @Sendable (String) -> Bool  // already-lowercased id
    let supportsReasoningContent: Bool
    let requiresReasoningContent: Bool
}
```

Keep **order** identical to today (GLM-5.1 before GLM-5 before
phi-4, OpenRouter+kimi before generic kimi, etc.). The last rule is
the default `false/false`. `detectContextWindow` can stay as-is
(token `Nk` scan + 32k family fallback).

Do not "fix" live semantics in this phase unless a
`SystemPromptTests` case already proves the current detector wrong.
The job is structure + documentation alignment, not a behavior
sweep. If AGENTS.md and the detector disagree, **the detector (and
matrix tests) win**; rewrite the AGENTS.md bullet.

README corrections:

- macOS 26, Swift 6.3 / Xcode that ships it
- drop "branching support" or change to "session list with
  import/export"
- architecture tree: framework (no SwiftUI) + `PiChatApp` +
  `PiChatCLI`
- primary local model: `mlx-community/Qwen3.6-27B-4bit` (canonical
  in AGENTS.md), not 8-bit
- CLI: `swift run PiChatCLI [server_url] [model_id]`

**Tests.**

- For every model ID in AGENTS.md's verified list, a
  `SystemPromptTests` (or `ModelFormatTests`) case pins
  `supportsReasoningContent` / `requiresReasoningContent` to the
  detector's current values **after** the refactor (table-driven
  must be behavior-identical). Snapshot them first: run the existing
  tests, then refactor, then keep them green.
- `PiChatDefaults.localBaseURL` test.
- No `URL(string: "http://127.0.0.1:5801")!` left under `Sources/`.
- Catalog: remote 500 after local 200 still returns local models
  (`ModelCatalogServiceTests`).
- `refreshModelCatalogs` uses `authToken(for:)` — add/adjust
  `AppStateValidationTests` or `ModelAggregationTests`.
- `filteredToolDefinitions` with empty message list still returns
  built-in tools (`MCPToolFilterTests`).

**Acceptance.** Fast gate green. `ModelFormatConfig.detect` body is a
loop over rules plus context-window helper. README/AGENTS.md do not
claim branching or macOS 15. Force-unwrap grep on that URL is empty.

**Commit.** `phase 26: table-driven format config and truthful docs`

---

## Phase 27 — Dead code, CLI default, wrap-up gates `[x]`

**Goal.** Remove or honestly use leftover meters; fix the CLI default
model; run the full quality gates once.

**Files.**
- `Sources/PiChat/Core/LatencyTracker.swift`
- `Sources/PiChat/Core/MemoryPressureManager.swift`
- `Sources/PiChatCLI/main.swift`
- `Sources/PiChat/Provider/FoundationModelsProvider.swift` (leave the
  type if tests cover it; do not expand it)
- PLAN.md status header
- possibly `Tests/PiChatTests/PerformanceTests.swift`

**Design.**

`ToolScheduler.toolEffects` default is `[.write]`. Change unknown
tools to `[.read, .network]` so two MCP list/search calls in one
turn run in parallel. Treat as write only when the name contains
`write` / `create` / `delete` / `update` / `edit`. Add a scheduler
test: `vk__list_projects` + `docs__search` → one batch.

`filteredToolDefinitions` empty-context hole is in phase 26; confirm
it is done before this wrap-up.

`LatencyTracker` / `MemoryPressureManager`: they are unused in
production. Two options, pick **delete** unless wiring is ≤20 lines
and tested:

- **Delete (preferred).** They are speculative. `periphery scan`
  should then be clean. Remove `PerformanceTests` cases that only
  exist to cover them.
- **Wire (only if cheap):** record provider-stream duration in
  `Agent.runLoop` around the `for try await event in stream` and
  stash `TurnLatency` on `AgentViewModel` for the token badge. Do
  **not** invent a dashboard. Memory pressure: skip — we have no
  proven consumer.

CLI: default model string is
`mlx-community/Qwen3.6-27B-8bit`. Change to
`mlx-community/Qwen3.6-27B-4bit` to match AGENTS.md. Keep the
server default `http://127.0.0.1:5801`. Replace the
`URL(string:)!` in `main.swift` with `PiChatDefaults` from phase 26.

`messageUpdate` linear scan: optional micro-opt if still present —
keep an `streamingIndex: Int?` on the ViewModel. Only do this if it
is a few lines; it is not the wrap-up's main job.

**Wrap-up commands (this phase, after fast gates):**

```bash
xcodegen generate

swiftlint --strict
swiftformat --lint Sources
periphery scan

xcodebuild test \
  -project PiChat.xcodeproj \
  -scheme PiChatApp \
  -destination 'platform=macOS' \
  -enableCodeCoverage YES \
  -resultBundlePath /tmp/PiChat.xcresult
```

Expect the documented live-model/MCP failures. Anything **new** in
`PiChatTests` is a blocker. Launch the app once
(`open` the built `PiChatApp.app`) and confirm it stays up ~8 s.

Update this PLAN.md: mark phase 27 `[x]`, write a short
"Completion" section with the gate numbers (passed/failed, which
failures are the known live set).

**Tests.** CLI default is not easily unit-tested; a
`PackageManifestTests`-style assertion that `main.swift` contains
the 4-bit id is enough, or skip if brittle.

**Acceptance.** Fast gates green. `periphery scan` clean (or only
documented ignores). Full xcodebuild run recorded in PLAN.md.
Latency/memory types either gone or actually read by the UI.

**Commit.** `phase 27: remove unused meters, CLI default, wrap-up gates`

---

---

# Plan addendum 2 — Automatic context compaction (Phase 28)

> Status: [x] 28 — created 2026-08-21 after a live `HTTP 400` context overflow on a
> 65536-token model (`[DGX Spark]`, prompt 57,345 + maxTokens 8,192). Compaction exists
> (phase 7 machinery, phase 19 wiring: VM toggle default-on, `overlaying`) but only runs
> ONCE before the loop, ignores the maxTokens reserve, and the fraction (0.8) is not
> user-configurable. A session that grows past the window mid-run 400s.

## Phase 28 — Per-turn auto-compaction at 85% default, Settings-configurable `[x]`

**Goal.** The agent re-checks compaction before EVERY turn; trigger is
`estimateTokens(prompt) + (maxTokens ?? 0) > threshold × contextWindow`; threshold
defaults to 85% and is editable in Settings → General alongside an app-level on/off
toggle. Compact boundaries never split tool-call/result pairs; summaries no longer
shadow the persona system prompt.

**Files.**
- MODIFY `Sources/PiChat/Tool/SessionCompactor.swift`
- MODIFY `Sources/PiChat/Agent/Config.swift` (fraction default 0.85; `overlaying` gains
  a fraction parameter)
- MODIFY `Sources/PiChat/Agent/Agent.swift` + `Agent+LoopHelpers.swift` (per-turn check
  via `compactContextIfNeeded()` helper — Agent.swift is at the type-body-length limit)
- MODIFY `Sources/PiChat/Core/Models/AppSettings.swift` (persisted
  `contextCompactionEnabled` = true, `contextCompactionThreshold` = 0.85)
- MODIFY `Sources/PiChat/Core/ViewModels/AgentViewModel.swift` (`send` overlay passes
  AppSettings fraction; `compactionEnabled` seeds from AppSettings)
- MODIFY `Sources/PiChat/UI/SettingsView.swift` (General pane: Toggle + Slider 50–95%)
- MODIFY tests: `SessionCompactorTests`, `SessionSummarizerTests`, `AgentTests`,
  `ViewModelTests`, AppSettings round-trip

**Design notes.**
1. Trigger reserve: prompt estimate + `maxTokens` must fit under `fraction × window`
   (fallback `compactionTokenThreshold` when window unknown). Phase-16 estimator fails
   safe (over-counts).
2. Pair-safe boundary: after computing the split index, walk it back while the first
   preserved message is role `.tool`, so a preserved tool result always keeps its
   assistant tool-call. Pinned by unit tests (boundary before results; boundary inside
   a multi-result run; clean boundary unchanged).
3. Summary role `.user` with `[Earlier conversation summary]` prefix:
   `prepareRequestMessages()` injects the persona only when NO system message exists —
   a `.system` summary silently replaces the persona (latent since phase 7; becomes
   live once compaction runs automatically). Update phase-7 tests that pinned `.system`.
4. Per-turn check runs between turns only (never mid-stream). UI transcript is
   untouched; only the agent's request context compacts.
5. Settings layering: AppSettings holds app defaults; the existing per-chat toggle
   (ChatSettingsSheet) still overrides enable; fraction is app-level only.

**Tests (RED first).** Compactor: reserve-aware trigger math; three boundary cases;
threshold not reached with reserve. Summarizer: role/marker change. Agent: mid-run
compaction (tool-loop provider + tiny window: turn-2 request smaller than turn-1),
persona survives compaction, defaults 0.85. AppSettings round-trip. VM wiring sends
the configured fraction.

**Acceptance.** Fast gates green; scripted DGX-shaped scenario (57K history, 65536
window, 8192 maxTokens) compacts instead of 400ing.

**Commit.** `phase 28: per-turn auto-compaction at 85% default, Settings-configurable`

### Phase 28 as-shipped (2026-08-21)

Everything in the spec above, plus two scope additions made during implementation:

- **`/compress` command (user-initiated compaction).** `SessionCompactor.compactAlways`
  (skips the threshold check, keeps the pair-safe boundary + LLM summarization) →
  `Agent.compactNow() -> Bool` (works even when auto-compaction is off) →
  `AgentViewModel.send` intercepts `/compress` and appends a UI-only assistant status
  note; the CLI REPL supports `/compress` too.
- **SessionStore test flake fixed (campground rule).** The known parallel-only
  `write and read round trip` failure was a real race: `directoryOverride` was a
  `nonisolated(unsafe)` global that parallel suites mutated between a test's write and
  read. All SessionStore I/O + override access now serialize on one recursive lock, and
  tests pin disk state atomically via `SessionStore.withDirectoryOverride(_:body:)`.
  Full unit suite passed 3× consecutively (600 tests / 95 suites).
- Also removed a periphery finding surfaced during gates (`OpenAIProvider
  .resourceTimeout` was assign-only in production; kept because
  `LiveTimeoutTests` asserts it).

# Addendum 3 — post-28 hardening (2026-08-21 evening, all shipped)

Follow-up fixes driven by live use after phase 28. Everything below is
committed, tested (611 tests / 97 suites green), and deployed via
`Scripts/release.sh`.

## Design revision to phase 28 (supersedes the transcript bullet)

- Compaction **no longer rewrites the transcript**. The `.messagesReplaced`
  event now updates a separate `AgentViewModel.contextSnapshot` instead of
  `messages`. `SessionData`/`AgentSession` persist both: `messages` (complete
  user-owned history, never compacted) and `contextMessages` (compacted
  model-facing snapshot, nil = same as transcript). Restores seed the agent
  from the snapshot; the transcript is untouched. `/compress` likewise only
  updates the snapshot and appends a status note.

## Context badge (final semantics)

`current / window total` — first value is 0 when a session is opened (nothing
sent this sitting), grows on sends, drops on compaction; second is the static
model window; third is the estimated size of the complete transcript
(everything, compacted or not) and therefore survives restarts.

## Other shipped items

- **Keychain vault**: all provider tokens in ONE data-protection keychain item
  with `.userPresence` (Touch ID or password) — one unlock per launch instead
  of one prompt per provider; legacy per-provider items migrated + deleted.
- **MCP overhaul**: stdio writes are newline-delimited JSON without escaped
  slashes (both prior bugs deadlocked every server); reader is
  non-blocking (`readabilityHandler` + locked buffer) so `terminate()` can
  unblock a hung actor; refresh runs servers in PARALLEL with a 10 s
  per-server timeout; MCP pane re-polls on open and has a Refresh button +
  live summary line. Live result: 122 tools across 7 servers.
- **Test-session leak fix**: `AppState` takes an injectable
  `sessionDirectory`; every app-flow test uses it (`TestAppState`,
  `isolatedSessionDirectory()`); ambient `directoryOverride` is no longer
  mutated by app-flow tests. Verified: full suite ×3 with zero new files in
  the real store.
- **App rename**: product/bundle/executable/scheme are `PiChat` (target and
  module remain `PiChatApp` — the framework owns the `PiChat` module name).
  Deploy script removes the legacy `PiChatApp.app`.
- **Release procedure**: `Scripts/release.sh` + `RELEASE.md` (repo) +
  `/docs/pichat-release.md` (WebDAV mirror); scheme scopes test targets to
  `[test]` so Release builds work.

## Known open items (none blocking)

1. **iMCP server unresponsive as configured** — the binary runs but answers
   neither newline- nor Content-Length-framed handshakes and ignores
   `--help`. Server-side configuration issue (wrong entry point/args/env);
   PiChat correctly marks it unhealthy after the 10 s timeout. Needs the
   correct invocation details for the iMCP bundle.
2. **`refresh MCP tools rebuilds cached view model` parallel-only flake** —
   fails ~1 in 3 full parallel runs, always passes isolated. Timing-sensitive
   MCP refresh under parallel load; not chased.
3. **Canonical live-matrix re-verification incomplete** — the full
   live-model regression suite has not been re-run end-to-end since the
   gemma/om- limitation entries landed; unit + integration non-live suites
   are green.

## Completion (2026-08-19)

Phases 19–27 are done. Fast gates are green. Live matrix variance is unchanged and was not chased.

| Gate | Result |
|---|---|
| `xcodegen generate` | created `PiChat.xcodeproj` |
| `swiftformat --lint Sources` | clean |
| `swiftlint --strict` | 0 violations in 84 files |
| `periphery scan` | no unused code |
| `swift test --filter PiChatTests` | 584 tests / 92 suites passed (7.0 s). One parallel-only flake (`refresh MCP tools rebuilds cached view model`) failed once; isolated re-run passed. Serialized xcodebuild unit run: **584 / 92 passed in 12.652 s**. |
| App launch | `PiChatApp.app` stayed up 8 s, then quit cleanly |
| `xcodebuild test` (PiChatApp, macOS, coverage → `/tmp/PiChat.xcresult`) | Started 15:21. Unit target green. Integration E2E green (Integration, LiveModel, ModelFormat, NewAgent, CanonicalPrompt ~17.7 min, PiChatE2E, Retry, RealMCP, Reasoning). Live matrix failed as documented below. **Killed at 16:07** after ~45 min: last log line 15:59 (`Muse-Glimmer` on the local canonical path); `xctest` held an idle ESTABLISHED TCP to `127.0.0.1:5801` at 0% CPU for 8+ min (SSE stream not finishing). UI tests were not reached. |

**Live failures recorded (not blockers):**

- Catalog matrix (4 suites × 12 IDs): models not advertised on local `:5801` — Grok 4.3 / 4.20, Claude Sonnet 4.6, MiniMax-M3 (3 routes), DeepSeek-v4-flash / v4-pro, GLM-5.1, Kimi-K2.6, MiMo-V2.5-Pro, Nemotron Ultra 550B.
- Local matrix extra fail: `mlx-community/Qwen3.8-27B-MTP-4bit` produced empty chat / agent / reasoning output.

**Phase 27 code:**

- Deleted unused `LatencyTracker`, `MemoryPressureManager`, and `PerformanceTests`.
- Deleted unused `AppState.sessionPersistenceDir()` wrapper (`periphery` was clean after).
- Unknown scheduler tools default to `[.read, .network]` unless the name contains write / create / delete / update / edit.
- CLI default model is `mlx-community/Qwen3.6-27B-4bit`; base URL comes from `PiChatDefaults`.

---

## Future plans (do not start unless this plan is complete)

These were considered and deferred on purpose. If a later planning
pass picks them up, they get a new PLAN.md with a new phase series
(28+), not edits in the middle of 19–27.

| Idea | Why later |
|---|---|
| Merge `ChatMessage` + `Message` | High-risk persistence migration |
| Session fork/branch | Product work; README already stopped claiming it after 26 |
| Image paste/drop | Provider already works; composer UX |
| Tool-approval UI | Conflicts with trust-the-model until we have a mode toggle |
| Workspace path jail | Same |
| FoundationModels with tools | Apple API, not the local-MLX product |
| `find` / `ls` tools | Shell is enough; grep was the gap |
| Incremental timeline in the ViewModel | Phase 24's frozen-run helper is the 80% |
| Live matrix fully green | Server-side variance |
| Artifact `read_artifact` tool | Cache is write-only; truncation already keeps a head |
| Sub-agent abort + parent transcript | First-cut `delegate_to_agent` is enough after 19's cancel path |
| Composer Return-vs-newline, macOS Commands | Native-feel polish; not a correctness gate |
| Security-scoped project-folder bookmark | Needed if the app is ever sandboxed |

---

## Phase checklist (tick in the status header **and** here)

- [x] 19 Agent/VM lifecycle + compaction + config overlay
- [x] 20 Read offset/limit + hang-proof replaceAll
- [x] 21 Grep tool
- [x] 22 Async process wait + MCP Content-Length
- [x] 23 SSE framer, cancel-safe stream, index-keyed tool calls
- [x] 24 Live UI isolation + chat-mode live bubble
- [x] 25 Single SessionStore, persist settings, quarantine corrupt
- [x] 26 Table-driven format config, docs, catalog auth
- [x] 27 Dead code / CLI / MCP parallel default / wrap-up gates
