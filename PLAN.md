# PLAN.md — Freehand lessons: meter, self-managed context, adaptive scaffolding, runtime description, project trust (Phases 39–44)

> **Status header — update this block in every phase commit.**
>
> - Plan created: 2026-12-07.
> - Phases: 39 (context meter) → 40 (runtime description) →
>   41 (model-managed context) → 42 (model-adaptive scaffolding) →
>   43 (trust-gated project instructions) → 44 (docs + wrap-up gates)
> - Progress: [x] 39 [x] 40 [x] 41 [x] 42 [x] 43 [x] 44
> - Origin: microsoft/FreeHand (Zeng et al. 2026, *Freehand: The Bitter
>   Lesson Comes to Agent Harnesses*, arXiv:2612.02442). FreeHand gives a
>   frontier model a ~200-word descriptive runtime prompt, one `bash`
>   tool, model-managed context, and a per-turn meter (context, tokens,
>   cost, time). Its own results reverse on weaker models: first-party
>   harnesses win with GPT-6 Sol, Sonnet 5.5 and DeepSeek V4.1 Flash.
>   PiChat serves both frontier APIs and small local MLX models, so the
>   transferable lesson is **adaptive** scaffolding, not minimalism
>   everywhere.
>
> **Historical archive**: phases 1–28 live in `PLAN-19-28.md`; phases
> 29–38 (usage accounting, deferred MCP, failure economics, sub-agent
> hygiene, thin prompt, world-state tests, calibrated context, provider-
> owned selection, CLI streaming, session-derived selection) live in
> `PLAN-29-38.md`. Both are complete. Do not re-open them unless a
> regression appears. This document is the next plan, not an append.

---

## Verdict (read this first)

FreeHand's headline is "delete the harness", and most of that does **not**
transfer. PiChat's five primitives plus the MCP seam are deliberate, and
local models that emit XML tool-call markup need structured tool
definitions. Do **not** collapse the catalog to one `bash` tool, delete
auto-compaction, or rewrite the persona into a 200-word prompt.

Four mechanisms do transfer, and one security practice does:

1. **The model should see its own budget.** PiChat already measures usage
   (`ChatUsage`, `RunOutcome`, token calibration) but the model never sees
   it. A one-line meter appended to each request is cheap and lets the
   model decide when to shorten output, prune, or stop.
2. **The model should be able to edit its own context.** PiChat only
   compacts at a threshold. A narrow `context` verb (`status`, `prune`)
   gives the model agency while auto-compaction stays the safety net.
3. **Scaffolding intensity should follow the model.** FreeHand beats
   frontier first-party harnesses and loses to them on weaker models.
   PiChat already classifies models in `ModelFormatConfig`; extend that to
   prompt guidance, compaction aggressiveness, MCP schema cap, and meter
   verbosity.
4. **Describe the runtime, don't prescribe a workflow.** PiChat's prompt
   is a persona plus a path line. Add stable runtime facts (platform,
   project folder, capability summary) and keep everything that changes
   per turn in the meter trailer, so the cacheable prefix stays stable.
5. **Treat repository instructions as untrusted input.** `AGENTS.md`
   currently loads sub-agent definitions automatically. Gate that on an
   explicit per-folder trust decision.

Cost in dollars is deliberately out of scope: no pricing field exists in
`ProviderProfile` or the catalog, so the meter reports tokens and elapsed
time; add a cost field only when a price source exists.

---

## Current baseline (do not regress)

Recorded 2026-12-07 on `main` (working tree has an untracked `build/`
directory that is **not** part of this plan; leave it alone or ignore it).

| Area | State | Do not redo |
|---|---|---|
| Agent loop | `Agent.runLoop` — loop tracker, soft handoff, max-iter close, vision retry, mid-stream resume, per-turn compaction, clamp, window learning | Phases 12–16, 19, 28, 35 |
| Five primitives | `read` / `grep` / `write` / `edit` / `shell`; `ShellTool` already takes a model-set `timeoutSeconds` | 20, 21 |
| MCP filter | `filteredToolDefinitions` + `MCPToolKeywordIndex`; grow-only `exposedMCPNames`; `mcp_list` as a result | Keep; phase 41 only adds `context` to the emission order |
| Loop tracker | warn → veto → breaker (`ToolLoopTracker`) | Keep thresholds |
| Compaction | Per-turn, 85% default, calibrated estimate, clamp, pair-safe split, transcript untouched | 28, 34, 35 |
| System prompt | `ProjectContext.buildSystemPrompt` is path-only; no file bodies | Phase 33 |
| Usage pipeline | Provider `.usage` → Agent `.usageUpdate` (stamped) → ViewModel sums → CLI line | Phase 29 |
| Project instructions | `AppState.reloadSubAgentDefinitions` parses `AGENTS.md` whenever a project folder is set | Phase 43 changes this deliberately |
| Tests | `swift test --filter PiChatTests` green at the start of phase 39 (674 tests / 106 suites as of phase 36; re-record the count in the phase 39 commit message) | Keep green |

Known non-blockers (do not chase unless a phase introduces a *new*
failure):

- Live-matrix catalog IDs not advertised on `:5801`; server-side variance.
- `refresh MCP tools rebuilds cached view model` parallel-only flake.
- Wall-clock-sensitive tests (`agent executes compatible tools in parallel`,
  `send shows live thinking for compatibility models`) intermittently exceed
  their thresholds under full-suite parallel load; both pass in isolation.
- Untracked `build/` directory in the repo root.

---

## Findings the phases address (evidence)

Citations are signatures, not frozen line numbers. Locate by name.

### A. The model never sees its budget (high)

- `Agent.runLoop` accumulates `runPromptTokens`, `runCachedTokens`,
  `runMaxSchemas` into `RunOutcome`, and the ViewModel shows a badge, but
  `prepareRequestMessages()` sends none of it back to the model.
- `AgentViewModel` tracks `contextTokensUsed`, `lastUsage`,
  `sessionPromptTokens`, `sessionCachedTokens`, `wastedPromptTokens`.
  That is a user-facing instrument only.
- There is no elapsed-time measurement per run anywhere in the framework.
- FreeHand shows context, tokens (cached share), cost and elapsed after
  every turn, and its paper credits the meter as part of handing
  decisions to the model.

### B. Context is managed only by the harness (high)

- `SessionCompactor.compactIfNeeded` fires at
  `triggerFraction × contextWindow` (default 0.85) or on `/compress`.
  The model cannot drop a stale 40k-token tool result it no longer needs;
  it can only wait for the threshold or ask the user.
- `ContextClamp` degrades blindly when the tail is oversized. A model that
  could prune deliberately would make the clamp a rarer last resort.
- `SessionCompactor.pairSafeSplitIndex` already encodes the invariant a
  model-driven prune must honor: never split an assistant tool call from
  its tool results.

### C. One scaffolding for every model (high)

- `ModelFormatConfig.detect` classifies wire format (native vs XML tool
  calls, reasoning channel, context window). It does not classify how much
  scaffolding a model needs.
- FreeHand's own table reverses: Codex 34.9% vs FreeHand 29.2% with GPT-6
  Sol; Claude Code 41.6% vs 34.9% with Sonnet 5.5; DeepSeek Harness 28.9%
  vs 23.8% with DeepSeek V4.1 Flash.
- PiChat's verified list is dominated by local MLX models, which are the
  weak-model population in that result. A global minimal prompt would
  hurt exactly the models PiChat runs most.

### D. The runtime description is thin (medium)

- The rendered prompt is `base` + a think instruction for non-reasoning
  models + `Project folder:` and one path sentence. It never says what
  platform it is on or what kind of tools exist.
- Injected file bodies were removed in phase 33; keep it that way.
- Anything dynamic (context used, tools exposed, turn, elapsed) must not
  go in the system prompt: it changes per turn and busts the prefix cache
  that phase 30 worked to stabilize.

### E. `AGENTS.md` is loaded without consent (medium–high)

- `AppState.reloadSubAgentDefinitions()` reads `AGENTS.md` from the
  project folder and turns `### name` sections into sub-agent
  definitions with their own tool lists. Repo content decides tool policy.
- `WorkspaceContextBuilder` also ranks `AGENTS.md` as a key file, though
  production no longer calls it.
- FreeHand: repository content is untrusted input; `AGENTS.md` and project
  skills load only in folders the user has trusted.

---

## Deliberately not in this plan

- Replacing the five primitives (or the MCP client) with a single `bash` tool.
- Removing auto-compaction. It stays as the safety net; phase 41 is additive.
- Replicating FreeHand's benchmarks or expanding the live model matrix.
- A dollar-cost meter. No pricing data exists in the repo; tokens + elapsed
  time only.
- Dynamic tool creation by the model (generating new tools), beyond what
  `shell` already allows.
- Rewriting the default persona or adding workflow rules to frontier prompts.
- Tool-approval UI, workspace path jail, new provider protocols, new
  builtins beyond the `context` control verb.
- Session fork/branch, image paste/drop, `ChatMessage`/`Message` merge.

---

## Ground rules (binding for every phase)

1. Follow `AGENTS.md` exactly: TDD (red → green → refactor), no
   force-unwraps outside test fixtures, minimal comments, `@MainActor`
   only for ViewModels. The PiChat framework target has **zero SwiftUI
   imports** (`App` and `UI` are excluded from the framework target in
   `Package.swift`).
2. **Red first**: write the failing test, run it, confirm the specific
   failure. Only then implement.
3. Fast gate loop per phase (repo root):

   ```bash
   swift test --filter PiChatTests
   swiftlint --strict
   swiftformat --lint Sources
   ```

   If format drifts: `swiftformat Sources` then re-lint.
4. Do **not** run `xcodegen` (the repo migrated off it). `PiChat.xcodeproj`
   is the Xcode 27.2 JSON format and `project.xcproj` is the source of
   truth. `swift test` needs no project file. If a phase truly needs the
   Xcode project updated for a new file, use the `xcodeproj` CLI and then
   `xcprojformatter --update PiChat.xcodeproj` (see `AGENTS.md`).
5. Commit per phase: `git commit -m "phase N: <summary>"` **including this
   PLAN.md** (checkboxes + status header), then `git push origin main`.
6. Full `xcodebuild test` + `periphery scan` run **once** in phase 44, not
   per phase. Live-matrix variance is documented — do not chase it. Any
   *new* unit failure is a blocker.
7. Keep diffs scoped. If a spec step conflicts with the code you find,
   trust the code, adapt minimally, and record the deviation in the
   commit message and in a short `### Phase N as-shipped` note.
8. `Agent.swift` is near the `type_body_length` limit (600). Prefer
   function-local state and parameters over stored properties. If a stored
   property is unavoidable it must live on the Agent type body, so shrink
   something else or justify it in the commit message. Helpers go in
   `Agent+Tools.swift`, `Agent+LoopHelpers.swift` or `Agent+Lifecycle.swift`.
9. Do not enable tool approval, path jails, new provider protocols, or
   extra builtins. The `context` verb in phase 41 is an agent-control
   command, not a filesystem tool; the spec explains its interception.

---

## Phase dependency graph

```
39 meter ──► 40 runtime description ──► 42 adaptive scaffolding
                                            ▲
41 context tool ────────────────────────────┘
43 project trust (independent)
44 wrap-up (requires 39–43)
```

A phase may be executed in order only. Do not start 42 before 40 and 41
are green; 43 can be done any time after 39 but ships in order.

---

## Resume protocol (cold start)

An agent with no memory of prior sessions must:

1. `cd /path/to/PiChat && git status && git log --oneline -12`.
2. Read **this** PLAN.md top to bottom. Cross-check the status header and
   checkboxes against `git log` (completed phases are `phase N: …`
   commits). Do not execute from `PLAN-19-28.md` or `PLAN-29-38.md`.
3. **Dirty tree check.** If the tree is dirty, finish or restore that work
   before starting a new phase. An untracked `build/` directory is a known
   artifact, not work in progress.
4. Find the first unchecked phase. Read its spec **and** the current state
   of every file it lists (search by the quoted signatures). If an earlier
   phase is half-done, finish or repair it first.
5. Execute the phase spec exactly: tests first, implementation, fast
   gates, commit + push with PLAN.md updated.
6. If the session dies mid-phase, the next agent starts at step 1.
   Partial work in the working tree is the resume point.

---

## Phase 39 — Model-facing context meter `[x]`

**Goal.** Every request ends with one compact meter line the model can
read: estimated context, window, last prompt/cached/completion tokens,
schema count, turn index, elapsed time. The meter is never persisted.

**Why.** Finding A. This is the instrument that makes phases 41 and 42
actionable: the model cannot decide to prune if it cannot see how close it
is to the threshold.

**Files.**
- ADD `Sources/PiChat/Agent/ContextMeter.swift`
- ADD `Tests/PiChatTests/AgentTests/ContextMeterTests.swift`
- MODIFY `Sources/PiChat/Agent/Config.swift` (`meterEnabled`)
- MODIFY `Sources/PiChat/Agent/Agent+LoopHelpers.swift`
  (`compactionOverheadTokens()`; a small `appendingMeter(_:to:)` helper if
  it keeps `Agent.swift` short)
- MODIFY `Sources/PiChat/Agent/Agent.swift` (`runLoop` locals + injection;
  **no new stored properties**)
- MODIFY `Sources/PiChat/Core/ViewModels/AgentViewModel.swift`
  (`overlaying` call passes the setting)
- MODIFY `Sources/PiChat/Core/Models/AppSettings.swift`
  (`contextMeterEnabled`, default true)
- MODIFY `Tests/PiChatTests/AgentTests/AgentTests.swift` (request capture)
- MODIFY `Tests/PiChatTests/AppSettingsTests.swift`

**Design.**

```swift
public struct ContextMeter: Sendable, Equatable {
    public enum Detail: String, Sendable { case full, short }

    public var contextTokens: Int
    public var contextWindow: Int?
    public var compactionEnabled: Bool
    public var triggerFraction: Double
    public var promptTokens: Int
    public var cachedTokens: Int
    public var completionTokens: Int
    public var toolSchemaCount: Int
    public var turnIndex: Int
    public var elapsed: Duration
    public var detail: Detail

    /// Estimated tokens the meter itself adds to every request.
    public static let reserveTokens = 64

    public func rendered() -> String
    public func message() -> Message
}
```

Pinned render format (`detail == .full`):

```
[meter] context ~12.3k/32k (38%, compacts at 85%) · last prompt 12.1k (cached 9.8k) + completion 340 · 6 tools · turn 3 · 12s
```

Rules:

- `~` marks an estimate. Percent = `contextTokens / contextWindow`,
  clamped 0...100, rounded to the nearest integer.
- No window: `context ~12.3k/? (window unknown)`.
- Window present, compaction disabled: `(38%, compaction off)`.
- Window present, compaction enabled: `(38%, compacts at 85%)` using
  `triggerFraction`.
- `.short`: `[meter] ~12.3k/32k (38%) · turn 3 · 12s` (omit prompt,
  completion, tools; keep context, percent, turn, elapsed).
- Compact numbers: `< 1000` verbatim; `1000..<1_000_000` as `k` with one
  decimal, trimming a trailing `.0` (`12.3k`, `12k`); `>= 1_000_000` as
  `M` with one decimal (`1.2M`). One shared formatter, tested.
- Elapsed: `12s`, `1m04s`, `1h02m`. Rounded down to the second.
- `message()` returns a `.user` message whose text is exactly one line
  (the render, no newline) and whose `id` is fresh per call.

Injection (in `runLoop`, inside the stream loop, after `toolDefs` is known):

```swift
let meter = ContextMeter(
    contextTokens: predictedRequestTokens(requestMessages, toolCount: toolDefs.count),
    contextWindow: effectiveContextWindow,
    compactionEnabled: config.compactionEnabled,
    triggerFraction: config.compactionTriggerFraction,
    promptTokens: lastPromptTokens,
    cachedTokens: lastCachedTokens,
    completionTokens: lastCompletionTokens,
    toolSchemaCount: toolDefs.count,
    turnIndex: turnIndex,
    elapsed: runStart.duration(to: .now),
    detail: .full   // phase 42 turns this into config.meterDetail
)
let sentMessages = config.meterEnabled
    ? requestMessages + [meter.message()]
    : requestMessages
let predictedTokens = predictedRequestTokens(sentMessages, toolCount: toolDefs.count)
// pass sentMessages to provider.stream
```

- `runStart` is a function-local `let runStart = ContinuousClock.now` at the
  top of `runLoop`; `lastPromptTokens` / `lastCachedTokens` /
  `lastCompletionTokens` are locals updated in the `.usage` case (they hold
  the previous turn's values when the next request is built; zero on the
  first turn). No new stored state.
- The meter goes **last** so the cacheable prefix is untouched. It is
  applied to the local array only: `messages` must never contain it. A
  test asserts this after a run and after a second turn (exactly one meter
  per request, not accumulating).
- The meter is counted honestly in both directions:
  - `predictedRequestTokens(sentMessages, ...)` already counts the real
    meter text, so do **not** add the reserve there.
  - Compaction decides on `messages`, which never contain the meter. Add a
    helper `compactionOverheadTokens()` in `Agent+LoopHelpers.swift`
    returning `requestOverheadTokens() + (config.meterEnabled ?
    ContextMeter.reserveTokens : 0)`, and pass it as
    `SessionCompactor(requestOverheadTokens:)` in `performCompaction`.
- `meterEnabled` defaults to true in `AgentConfig`; `AppSettings`
  defaults to true; `AgentConfig.overlaying` gains
  `meterEnabled: Bool = true` (and passes it through in `send`).

**Tests (RED first).**

1. `rendered()` full: exact string for a fixture with known numbers;
   contains `%`, cached share, `tools`, `turn`, elapsed.
2. Number formatting: 999 → `999`, 1000 → `1k`, 12_340 → `12.3k`,
   999_999 → `1000k` (the k arm rounds to one decimal),
   1_000_000 → `1M`, 1_200_000 → `1.2M`.
3. Unknown window renders `/?` and does not divide by zero; compaction
   off renders `compaction off`.
4. `.short` omits prompt/completion/tools but keeps context/percent/
   turn/elapsed.
5. `message()` is `.user`, single line, no trailing newline.
6. Agent with a recording provider: after a one-turn run, the **last**
   message passed to `stream` starts with `[meter]`; `agent.messages`
   contains no `[meter]` text.
7. Two turns on the same Agent: each captured request has exactly one
   meter (count occurrences).
8. `meterEnabled == false`: no meter in the captured request.
9. `compactionOverheadTokens()` grows by `ContextMeter.reserveTokens`
   when the meter is enabled and equals `requestOverheadTokens()`
   otherwise (direct unit test).
10. Existing compaction / clamp / usage tests stay green.

**Acceptance.** Fast gates green. Meter present in every request, never in
`messages`, no new `AgentEvent` case (the CLI switch must keep compiling
without edits).

**Commit.** `phase 39: model-facing context meter`

### Phase 39 as-shipped

- Meter construction lives in `requestWithMeter(...)` (`Agent+LoopHelpers.swift`)
  returning a `ModelRequest` struct (`messages`, `toolDefs`, `predictedTokens`):
  inline construction pushed the `Agent` actor body to 607 lines (swiftlint
  limit 600) and a 3-tuple tripped `large_tuple`. No new stored properties or
  events.
- `PerTurnCompactionTests`' "mid-run tool result triggers compaction" case sets
  `meterEnabled: false` because the 64-token meter reserve shifts its pinned
  threshold; the reserve is covered directly by the
  `compactionOverheadTokens()` test.
- `runStart` uses `ContinuousClock().now` (instance) rather than
  `ContinuousClock.now`.
- `SubAgentTool` does not propagate `meterEnabled` to child configs, so
  sub-agents default to meter-on regardless of the parent setting. Out of
  this phase's file scope; revisit if it matters.

---

## Phase 40 — Descriptive runtime prompt `[x]`

**Goal.** The system prompt describes the runtime (platform, project
folder, capability summary, "workflow is model-decided") in a few stable
lines. Dynamic facts stay in the phase-39 meter.

**Why.** Finding D. FreeHand replaces a rule-heavy prompt with a
descriptive runtime prompt. PiChat's prompt is a persona plus one path
sentence. Add description, not rules, and keep the prefix stable.

**Files.**
- ADD `Sources/PiChat/Core/Models/RuntimeDescription.swift`
- MODIFY `Sources/PiChat/Core/Models/ProjectContext.swift`
- MODIFY `Sources/PiChat/Core/ViewModels/AgentViewModel.swift` (compose)
- ADD `Tests/PiChatTests/RuntimeDescriptionTests.swift`
- MODIFY `Tests/PiChatTests/ProjectContextTests.swift`
- MODIFY `Tests/PiChatTests/SystemPromptTests.swift` if it renders the
  project context

**Design.**

```swift
public struct RuntimeDescription: Sendable, Equatable {
    public var base: String
    public var platform: String          // injected in tests; production uses ProcessInfo
    public var projectPath: String?
    public var guidance: String         // "" until phase 42

    public func rendered() -> String
}
```

Rendered shape:

```
<base>

Runtime: PiChat agent on macOS 26.1 · tools: file and shell tools, plus MCP tools exposed on demand.
Workflow is model-decided; no fixed workflow is imposed.
Project folder: /Users/me/src/App
File and shell tools run in the project folder. Pass relative paths like "src/Foo.swift", or absolute paths.
```

Rules:

- The `Runtime:` line is always present, even with no project folder.
  (This deliberately changes the old nil-path contract of
  `buildSystemPrompt`, which returned `base` unchanged; update that test.)
- The `Project folder:` block appears only when a path exists. Keep the
  exact `Project folder:` substring and the relative-path instruction:
  existing tests and phase 33's guarantee depend on them.
- Platform: `ProcessInfo.processInfo.operatingSystemVersion` →
  `macOS <major>.<minor>`. Tests pass a fixed string; no test depends on
  the host OS.
- No timestamp, date, uptime, file contents, MCP server/tool names, or
  context window. All of those either change per turn or bust the prefix.
  The capability summary is a constant string, not derived from the
  registry.
- `ProjectContext.buildSystemPrompt(base:projectPath:)` stays the public
  entry point and delegates to `RuntimeDescription`, so existing call
  sites keep working. Composition order in `AgentViewModel.send` is:
  `base` → think instruction (unchanged) →
  `ProjectContext.buildSystemPrompt` (runtime block) → `guidance`
  (appended in phase 42). Pin the order with one test.

**Tests (RED first).**

1. With a path: contains `Runtime: PiChat agent on`, the platform string,
   `Project folder: <normalized path>`, and the relative-path sentence.
2. With `projectPath == nil`: contains the `Runtime:` line and does
   **not** contain `Project folder:`. (Rewrite the old nil test.)
3. Stability: two renders for the same path are equal after mutating a
   file in that directory (no file bodies, no timestamps).
4. No `__` in the rendered text (MCP names never leak into the prompt).
5. A path with a trailing slash and `..` normalizes exactly like
   `URL(fileURLWithPath:).path`.
6. `SystemPromptTests`: order is base → think → runtime (one assertion on
   index order, not exact string equality).

**Acceptance.** Fast gates green. Prompt is byte-identical across turns
for the same session settings; only the meter (phase 39) varies.

**Commit.** `phase 40: descriptive runtime prompt`

### Phase 40 as-shipped

- Kept the existing project-folder wording (`All read, write, edit, and shell
  tools use this as the working directory…`) instead of the spec's
  illustrative shorter sentence: `AppStateFactoryTests` and phase 33 pin it.
  The `Project folder:` substring and relative-path instruction are preserved.
- No change to `AgentViewModel.swift`: its existing call already composes
  base → think instruction → `ProjectContext` (runtime block) in the required
  order, now pinned by the new ordering test.

---

## Phase 41 — Model-managed context (`context` verb) `[x]`

**Goal.** The model can inspect its context (`status`) and drop older
messages it no longer needs (`prune`). Auto-compaction remains the safety
net. Pairing, the system prefix, and persistence semantics match the
compactor.

**Why.** Finding B. This is FreeHand's "the model edits its own context"
in PiChat's architecture, with the compactor's invariants reused instead
of reinvented.

**Files.**
- ADD `Sources/PiChat/Agent/ContextEditing.swift`
- ADD `Tests/PiChatTests/AgentTests/ContextEditingTests.swift`
- MODIFY `Sources/PiChat/Agent/Agent.swift` (interception after loop
  detection, before the scheduler; no new stored property)
- MODIFY `Sources/PiChat/Agent/Agent+Tools.swift` (advertise `context` in
  `filteredToolDefinitions`; canonical order)
- MODIFY `Sources/PiChat/Agent/Config.swift` (`contextToolEnabled`,
  default true)
- MODIFY `Sources/PiChat/Tool/SessionCompactor.swift` (extract the
  pair-safe boundary into a shared internal helper)
- MODIFY `Sources/PiChat/Agent/SubAgentTool.swift` (exclude `context`
  from the default child builtins)
- MODIFY `Tests/PiChatTests/AgentTests/MCPToolFilterTests.swift`
  (canonical emission-order test now includes `context`)
- MODIFY `Tests/PiChatTests/ToolTests/SessionCompactorTests.swift`
  (pair-safe helper stays covered)
- MODIFY `Tests/PiChatTests/SubAgentTests.swift` (child tool set)

**Design.**

Definition (builtin name, no `__`):

```json
{
  "name": "context",
  "description": "Inspect or edit your own context. action=status reports the context budget. action=prune removes older messages you no longer need and keeps the most recent ones.",
  "inputSchema": {
    "type": "object",
    "properties": {
      "action": { "type": "string", "enum": ["status", "prune"] },
      "keepRecent": { "type": "integer", "description": "For prune: messages to keep. Default 20, clamped 8...200." }
    },
    "required": ["action"]
  }
}
```

```swift
public enum ContextCommand: Sendable, Equatable {
    case status
    case prune(keepRecent: Int)
    case invalid(String)
    public static func parse(_ argumentsJSON: String) -> ContextCommand
}

public enum ContextEditor {
    public struct PruneResult: Sendable, Equatable {
        public let messages: [Message]
        public let removedCount: Int
        public var changed: Bool { removedCount > 0 }
    }
    public static func prune(_ messages: [Message], keepRecent: Int) -> PruneResult
    public static let summaryPrefix = "[Context pruned by the model"
}
```

Parsing: `keepRecent` clamped to `8...200`, default 20; a non-integer or
unknown action → `.invalid(reason)`.

Prune algorithm (mirrors the compactor):

1. `prefixCount = messages.first?.role == .system ? 1 : 0`.
   `messages.count <= prefixCount + 1` → unchanged (nothing to fold).
2. `protectedStart` = index of the last `.user` message (the current turn
   and the assistant tool-call message that follows it are never dropped).
3. `split = max(prefixCount, protectedStart, messages.count - keepRecent)`.
4. Walk `split` back while `messages[split].role == .tool` so an assistant
   tool-call message and its tool results stay together. Reuse the
   compactor's extracted helper; do not duplicate the loop.
5. If `split <= prefixCount` → unchanged.
6. Result = system prefix + one `.user` message
   `[Context pruned by the model: N older messages removed. Re-read a file or re-run a command if you need the details.]`
   + `messages[split...]`.

Agent interception (in `runLoop`, after `applyLoopDetection`, before
`ToolScheduler.planBatches`):

- Partition `allowedCalls` into `contextCalls` (`name == "context"` and
  `config.contextToolEnabled`) and `executableCalls`; keep the original
  order for the context calls.
- For each context call:
  1. `continuation.yield(.toolExecutionStart(toolCallID:toolName:))`.
  2. `.status` → render the phase-39 meter (`config.meterDetail`) plus
     message count and compaction threshold. No mutation.
  3. `.prune` → run `ContextEditor.prune`; if unchanged, say so.
  4. `.invalid` → explanatory error text; no mutation.
  5. Append a `.tool` message with `toolCallID: call.id`,
     `toolName: "context"` and the result text.
  6. Yield `.toolExecutionEnd(... .success(text))`,
     `.messageStart(result)`, `.messageEnd(result)`.
  7. If pruned, yield `.messagesReplaced(messages)` **after** the result is
     appended, so the ViewModel's `contextSnapshot` matches the model-
     facing array exactly (same contract as compaction).
- Then run the normal batch for `executableCalls`.
- `loopTracker.recordExecuted` still runs for all `allowedCalls` at the end
  (context calls count toward loop detection).
- If `contextToolEnabled == false`, the definition is not advertised. A
  call that arrives anyway goes through the normal registry path and fails
  as an unknown tool (existing error handling).

Sub-agents: `SubAgentTool`'s "empty tools means builtins" filter excludes
`context` alongside `mcp_list` and `delegate_to_agent`. Named `Tools:`
lists may still request it (same rule as MCP names).

Canonical emission order becomes:
`read, grep, write, edit, shell, context, mcp_list, delegate_to_agent`.

**Tests (RED first).**

1. Definition: name `context`, action enum has `status` and `prune`,
   `action` required, description contains `status` and `prune`.
2. Parse: `status`; `{"action":"prune"}` → default 20;
   `{"action":"prune","keepRecent":1}` → 8;
   `{"action":"prune","keepRecent":9999}` → 200;
   unknown action and malformed JSON → `.invalid`.
3. `ContextEditor.prune` unit:
   - system message preserved;
   - recent N kept, summary inserted once;
   - an assistant tool-call message immediately followed by tool results
     straddling the boundary is kept whole;
   - the last `.user` message and everything after it are never removed;
   - a conversation shorter than N is unchanged.
4. Agent integration (scripted provider, one turn): the model calls
   `context` with `{"action":"prune","keepRecent":8}`, then answers.
   Assert: summary marker in `agent.messages`; tool result exists with
   the matching `toolCallID`; `.messagesReplaced` was yielded; system
   message still first.
5. `status` does not remove anything (message count before/after differs
   only by the assistant tool-call and tool-result messages).
6. Invalid action: result text explains the error, run completes, no
   `.messagesReplaced`.
7. `contextToolEnabled == false`: `context` absent from the definitions
   passed to `stream`.
8. Sub-agent with an empty `Tools:` list does not see `context`.
9. Canonical order test updated to include `context` between `shell` and
   `mcp_list`.
10. Existing auto-compaction tests stay green (the model never pruning
    still compacts at the threshold).

**Acceptance.** Fast gates green. A pruned context still pairs every
tool call with its result, and the ViewModel snapshot equals
`agent.messages` after `.messagesReplaced`.

**Commit.** `phase 41: model-managed context verb`

### Phase 41 as-shipped

- `prune` computes the boundary as
  `min(protectedStart, max(prefixCount, count - keepRecent))`, not the spec's
  `max(protectedStart, count - keepRecent)`: the literal formula drops the
  last `.user` message whenever the current turn is longer than `keepRecent`.
  The shared pair-safe helper is still reused. `keepRecent` is therefore a
  lower bound on what is kept, never an upper bound.
- `status` renders the meter with `.full` detail (`AgentConfig.meterDetail`
  does not exist until phase 42; phase 42 switches it).
- Pair-safe helper tests live in `Tests/PiChatTests/SessionCompactorTests.swift`
  (the file's actual path).
- `Agent.run` overloads moved to `Agent+Lifecycle.swift` because the
  interception pushed the actor body past the 600-line `type_body_length`
  limit. No stored properties or new event cases were added.
- Note: `contextStatusText` calls `filteredToolDefinitions`, which has the
  existing grow-only `exposedMCPNames` side effect. Harmless, but a status
  call can expose MCP schemas for later turns.

---

## Phase 42 — Model-adaptive scaffolding `[x]`

**Goal.** Scaffolding intensity follows the model: frontier models keep
the descriptive prompt and user compaction setting; local/unknown models
get short guidance, earlier compaction, fewer MCP schemas, and a shorter
meter.

**Why.** Finding C and FreeHand's own reversal on weaker models. PiChat
already has the classification point (`ModelFormatConfig.detect`); this
phase adds a parallel, tested classifier for harness behavior. It must not
change wire format.

**Files.**
- ADD `Sources/PiChat/Core/Models/ModelScaffolding.swift`
- ADD `Tests/PiChatTests/ModelScaffoldingTests.swift`
- MODIFY `Sources/PiChat/Core/ViewModels/AgentViewModel.swift` (guidance,
  compaction `min`, meter detail)
- MODIFY `Sources/PiChat/Core/AppState.swift` (MCP schema cap for the
  parent config)
- MODIFY `Sources/PiChat/Agent/Config.swift` (`meterDetail`)
- MODIFY `Tests/PiChatTests/SystemPromptTests.swift` (one case per new
  family, per `AGENTS.md`)
- MODIFY `Tests/PiChatTests/ViewModelTests.swift` (threshold precedence)

**Design.**

```swift
public struct ModelScaffolding: Sendable, Equatable {
    public enum Guidance: String, Sendable { case descriptive, guided }

    public let guidance: Guidance
    public let promptAddendum: String
    public let compactionCeiling: Double
    public let mcpSchemaCap: Int?
    public let meterDetail: ContextMeter.Detail

    public static func detect(for modelID: String) -> ModelScaffolding
}
```

Classification (first match wins):

1. Local prefixes `mlx-community/`, `lmstudio-community/`, `prism-ml/`,
   `atomicchat/` (case-insensitive) → `.guided`. Local wins over family
   names: a local Qwen is still a small-model deployment.
2. Frontier families: `claude`, `sonnet`, `opus`, `gpt`, `gemini`,
   `grok`, `deepseek-v4-pro`, `glm-5`, `minimax-m3`, `kimi-k2`, `mimo`
   → `.descriptive`.
3. Everything else → `.guided` (safe default; FreeHand shows minimal
   harnesses hurt weaker models).

Values:

| Field | descriptive | guided |
|---|---|---|
| `promptAddendum` | `""` | short guidance, ≤ 60 words |
| `compactionCeiling` | `1.0` | `0.70` |
| `mcpSchemaCap` | `nil` (keep default 8) | `4` |
| `meterDetail` | `.full` | `.short` |

Guided addendum (no workflow steps, just posture):

```
Guidance for this model: act one step at a time and keep each tool result small. \
Prefer read/grep over shell for inspection. If the meter nears the compaction \
threshold, use the context tool to prune older messages. When a tool fails, \
change the approach instead of repeating the same call.
```

Application:

- `AgentConfig` gains `meterDetail: ContextMeter.Detail = .full`;
  `overlaying(...)` gains `meterDetail: ContextMeter.Detail = .full` and
  copies it. The phase-39 meter construction switches from the hard-coded
  `.full` to `config.meterDetail`, and `contextStatusText` (phase 41) does
  the same.
- `AgentViewModel.send`:
  `let scaffolding = ModelScaffolding.detect(for: agent.provider.modelID)`;
  `runtimeGuidance = scaffolding.promptAddendum`;
  `effectiveThreshold = min(AppSettings.contextCompactionThreshold,
  scaffolding.compactionCeiling)`; pass `meterDetail` through
  `overlaying`.
- `AppState.makeAgentViewModel`: `maxMCPSchemasPerRequest:
  scaffolding.mcpSchemaCap ?? 8`.
- No change to `ModelFormatConfig`, provider wire format, or the verified
  model list's format entries.

**Tests (RED first).**

1. Matrix (exact IDs from `AGENTS.md`):
   - `mlx-community/Qwen3.8-27B-4bit` → guided
   - `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` → guided
   - `Openrouter/anthropic/claude-sonnet-4.6` → descriptive
   - `Openrouter/x-ai/grok-4.3` → descriptive
   - `z.AI/glm-5.1` → descriptive
   - `OpenCode Go/minimax-m3` → descriptive
   - `OpenCode Go/deepseek-v4-pro` → descriptive
   - `Openrouter/moonshotai/kimi-k2.6` → descriptive
   - `Xiaomi MiMo/mimo-v2.5-pro` → descriptive
   - `foo/bar-unknown` → guided
2. Guided prompt contains the addendum; descriptive prompt does not.
3. Threshold precedence: user 0.9 + guided → 0.70; user 0.5 + guided →
   0.50; descriptive + user 0.9 → 0.90.
4. MCP cap: guided config has 4; descriptive has 8.
5. Meter detail: guided `.short`, descriptive `.full`.
6. `SystemPromptTests` gains one case per representative family
   (local guided, frontier descriptive) as `AGENTS.md` requires when
   model support changes.
7. Existing think-instruction tests stay green.

**Acceptance.** Fast gates green. No wire-format change; a frontier model
behaves exactly as before except it now gets the runtime description and
meter from phases 39–40. Local models compact earlier and see shorter
meter lines.

**Commit.** `phase 42: model-adaptive scaffolding`

### Phase 42 as-shipped

- `ProjectContext.buildSystemPrompt` gained a defaulted `guidance:`
  parameter (not in the plan's file list) so the addendum flows through the
  existing `RuntimeDescription` seam; existing call sites are unchanged.
- Threshold-precedence tests exercise
  `AgentViewModel.effectiveCompactionThreshold(user:scaffolding:)` (the exact
  helper `send` uses) instead of mutating global `AppSettings` in parallel
  tests, which races with `AppSettingsTests`.
- The MCP-cap test asserts the classifier values (`4` vs `nil ?? 8`): the
  parent `AgentConfig` is not observable from `AgentViewModel`. The `AppState`
  wiring is a one-line assignment, and `SubAgentTool` inherits the cap from
  the parent config.

---

## Phase 43 — Trust-gated project instructions `[x]`

**Goal.** `AGENTS.md` is parsed into sub-agent definitions only after the
user explicitly trusts the project folder. Trust is per canonical path,
persisted, revocable, and reflected in the UI.

**Why.** Finding E. Repository content currently decides which tools a
sub-agent may run. FreeHand treats repo content as untrusted input for
exactly this reason.

**Files.**
- ADD `Sources/PiChat/Core/Models/ProjectTrust.swift`
- ADD `Tests/PiChatTests/ProjectTrustTests.swift`
- MODIFY `Sources/PiChat/Core/Models/AppSettings.swift`
  (`trustedProjectPaths`)
- MODIFY `Sources/PiChat/Core/AppState.swift`
  (`isProjectTrusted`, `setProjectTrust`, guard in
  `reloadSubAgentDefinitions`)
- MODIFY `Sources/PiChat/UI/AgentChatView.swift` (folder menu toggle)
- MODIFY `Tests/PiChatTests/AppSettingsTests.swift`
- MODIFY `Tests/PiChatTests/AppStateFactoryTests.swift` (the `AGENTS.md`
  fixture now requires trust before definitions appear)

**Design.**

```swift
public enum ProjectTrust {
    public static func canonicalPath(for url: URL) -> String
    public static func isTrusted(_ url: URL, in trustedPaths: [String]) -> Bool
}
```

- `canonicalPath` = `url.standardizedFileURL.resolvingSymlinksInPath().path`
  (trailing slashes, `..`, and symlinks collapse to one form).
- `AppSettings.trustedProjectPaths: [String]` in `UserDefaults`, normalized
  and de-duplicated on write, stable-sorted for deterministic tests.
- Default is **untrusted**. `isTrusted` compares canonical strings exactly;
  trust is not inherited by subdirectories or parents.
- `AppState.reloadSubAgentDefinitions()`:
  - no project folder → `subAgentDefinitions = []`;
  - untrusted → `subAgentDefinitions = []` and
    `projectInstructionsBlocked = true`;
  - trusted → parse as today, `projectInstructionsBlocked = false`.
- `AppState.setProjectTrust(_ trusted: Bool)` updates the stored paths,
  calls `saveSettings()`, `reloadSubAgentDefinitions()`, and
  `sessionService.rebuildAllViewModelsForToolChange()` so an already-built
  agent loses or gains the sub-agent tool. Do it only when nothing is
  streaming (`ifNotStreaming` paths already exist in the rebuild APIs).
- UI: in the composer footer's project menu (the `Button`/`Menu` around
  `AgentChatView.swift:463–492`), add a `Toggle` labeled
  `Trust AGENTS.md` with a lock icon, enabled only when a project folder
  is selected. Binding: get `appState.isProjectTrusted`, set
  `appState.setProjectTrust($0)`. When untrusted, the folder button shows
  `folder.badge.questionmark` (or a small lock overlay) instead of
  `folder`.
- Migration note (put it in the commit message): existing users stop
  loading `AGENTS.md` sub-agents until they trust the folder. That is the
  intended security change; the toggle is the affordance.

**Tests (RED first).**

1. `canonicalPath`: trailing slash, `/a/b/../c`, symlink to a directory
   (create the symlink in a temp dir), and duplicate inputs all collapse.
2. `isTrusted`: exact path true; child of a trusted path false; parent
   false; different case follows the canonical string.
3. `AppSettings` round-trip: set `[" /tmp/a ", "/tmp/a", "/tmp/b"]` →
   `["/tmp/a", "/tmp/b"]`; default empty.
4. `reloadSubAgentDefinitions` with an `AGENTS.md` fixture:
   untrusted → `[]`; trusted → parsed definitions; revoke → `[]`.
5. Trust change triggers a rebuild of cached view models (assert with the
   same observable the MCP rebuild tests use).
6. The `AGENTS.md` fixture in `AppStateFactoryTests` is trusted explicitly
   before asserting definitions; a second case asserts untrusted is empty.
7. Existing project-folder save/restore tests stay green.

**Acceptance.** Fast gates green. No automatic `AGENTS.md` parse without a
trusted path; the app opens and the toggle reflects persisted state.

**Commit.** `phase 43: trust-gated project instructions`

### Phase 43 as-shipped

- `AppSettings` gained `trustedProjectPaths(in:)` / `setTrustedProjectPaths(_:in:)`
  so `AppState` tests use their injected `UserDefaults` while the standard
  API remains intact.
- `ProjectTrust.isTrusted` canonicalizes stored entries as well as the input,
  so a non-canonical stored path still matches; stored normalization stays
  trim/dedupe/sort.
- The project footer became a `Menu` with a lock-icon `Trust AGENTS.md`
  toggle; an untrusted folder shows `folder.badge.questionmark`.
- `ProjectTrust.swift` / `ProjectTrustTests.swift` are **not yet** in
  `PiChat.xcodeproj` (the `xcodeproj` CLI is not installed here). Phase 44
  must add every new source/test file to `project.xcproj` before `xcodebuild`.
- Pre-existing gates at base: `ReleaseVersionTests` fails reading the
  removed `project.yml`; `swiftformat --lint Sources` reports 14 files of
  drift under SwiftFormat 0.64.8. Neither was introduced by this phase.

---

## Phase 44 — Wrap-up: docs, full gates, completion `[x]`

**Goal.** One AGENTS.md bullet, full gate run recorded, completion table,
and the phase checklist closed.

**Files.**
- MODIFY `AGENTS.md` (one Philosophy bullet)
- MODIFY this PLAN.md (status header, checkboxes, completion section)
- MODIFY `README.md` only if a user-facing statement about `AGENTS.md` is
  now wrong

**Design.**

AGENTS.md, under Philosophy (not a new section):

```
Scaffolding scales with the model: frontier models get a descriptive runtime
prompt, a context meter and self-managed context; local/weaker models get short
guidance and earlier compaction. Evidence: Zeng et al. 2026, Freehand
(arXiv:2612.02442) — minimal harnesses win on frontier models and lose on
weaker ones.
```

Also add one line to the Skills/security area if the trust gate is not
mentioned elsewhere:

```
Project AGENTS.md is untrusted input: sub-agent definitions load only after
the user trusts the folder.
```

**Wrap-up commands (after fast gates):**

```bash
swiftlint --strict
swiftformat --lint Sources
periphery scan

xcodebuild test \
  -project PiChat.xcodeproj \
  -scheme PiChat \
  -destination 'platform=macOS' \
  -enableCodeCoverage YES \
  -resultBundlePath /tmp/PiChat-freehand.xcresult
```

Expect the documented live-model/MCP failures. Anything **new** in
`PiChatTests` is a blocker. Launch the app once and confirm it stays up
~8 s.

Update this PLAN.md: mark phase 44 `[x]`, write a short Completion
section with gate numbers and any deviations.

**Tests.** None new. The whole suite is the test.

**Acceptance.** Fast and full gates recorded below the phase. Every
checkbox ticked. `PLAN-29-38.md` remains untouched.

**Commit.** `phase 44: freehand lessons wrap-up and gates`

### Completion (2026-12-07)

Phases 39–44 are done: meter, runtime description, model-managed context,
adaptive scaffolding, project trust. All implementation phase commits are
pushed; the fast suite is green apart from the documented pre-existing
failure.

| Gate | Result |
|---|---|
| `swift test --filter PiChatTests` | **740 tests / 113 suites**, 1 failure: `ReleaseVersionTests` reads the removed `project.yml` (pre-existing at base) |
| `swiftlint --strict` | 0 violations / 95 files |
| `swiftformat --lint Sources` | 14 files of pre-existing drift under SwiftFormat 0.64.8; every new/changed file is clean |
| `xcodebuild test -only-testing:PiChatUnitTests` | **740 tests / 113 suites**, same single pre-existing failure; result at `/tmp/PiChat-freehand.xcresult` |
| `xcodebuild build -scheme PiChatApp` | **BUILD SUCCEEDED** |
| App launch | Debug `PiChat.app` stayed up 8 s, then quit |
| `periphery scan` | **Blocked by tooling**: Periphery's XcodeProj parser cannot read the Xcode 27.2 JSON `project.xcproj` (`XCodeProjError: doesn't contain a .pbxproj`). Not a code finding. |

`PiChat.xcodeproj/project.xcproj` was hand-updated (the `xcodeproj` /
`xcprojformatter` CLIs are not installed) to add `ContextEditing.swift`,
`ContextMeter.swift`, `ModelScaffolding.swift`, `ProjectTrust.swift`,
`RuntimeDescription.swift` and their five test files. `xcodebuild -list`
and the full unit run confirm the file lists are valid. `Sources/PiChatCLI`
is intentionally absent from the Xcode project (separate executable target).

Known non-blockers carried forward: `ReleaseVersionTests` (stale
`project.yml` expectation), wall-clock test flakes under parallel load, and
the untracked `build/` directory.

---

## Risks and mitigations

| Risk | Mitigation |
|---|---|
| A local chat template rejects a trailing `.user` message after tool results | Meter tests use the mock provider; if a live model rejects it, append the meter text to the last tool result instead and record the deviation. Do not put the meter in the system prompt (prefix instability). |
| Prune splits a tool-call/tool-result pair | Shared pair-safe helper + unit test + protected current turn. |
| Weak models get distracted by a long meter | Phase 42 shortens it to `.short` for guided models. |
| Adaptive classification is wrong for a model | Unknown defaults to guided (the safer side per FreeHand's reversal); it only changes prompt text, threshold ceiling, schema cap and meter detail. |
| Trust gate silently disables existing sub-agents | UI toggle + commit-message migration note + explicit tests. |
| Meter text pollutes persisted transcripts | It is appended to the local request array only; asserted in tests. |

---

## Future plans (do not start unless this plan is complete)

| Idea | Why later |
|---|---|
| Dollar cost in the meter | Needs a pricing field on `ProviderProfile` or the catalog |
| Model-written tools beyond shell | Unproven; PiChat's tool seam is deliberate |
| LLM-summarizing prune (rather than a placeholder) | `SessionSummarizer` exists; measure the deterministic prune first |
| Per-folder trust inheritance rules | Start strict (exact folder); relax only with user feedback |
| Re-benchmark against FreeHand-style baselines | Needs a benchmark harness and credentials isolation |
| Provider-prefix vs local model-ID collision (llmserverplus) | Namespace ambiguity, not a bug to rush: `Qwen/Qwen3.6-27B` routes to the Qwen provider by prefix even though a complete local copy exists. Needs a qualifier design + compatibility shim. Decision parked 2026-12-07 — see below |

### Parked: provider-prefix vs local model-ID collision (llmserverplus, decide later)

Observed 2026-12-07: `/Volumes/EnvoyUltra/models/Qwen/Qwen3.6-27B` is a complete
52 GB model, but `ModelServiceRouter.resolveService` matches provider names by
prefix before consulting the local service, so the ID goes to the Qwen cloud
provider, which answers `Model not exist`. `mlx-community/Qwen3.6-27B-4bit`
works because `mlx-community` is not a provider.

Rejected option: "local IDs win over provider prefixes" only inverts the
ambiguity; when an ID exists on both sides, one becomes unreachable.

Options to weigh (no decision yet):

1. Explicit provider syntax with a reserved separator that cannot appear in an
   HF ID (`provider::model` or `provider@model`), advertised in `/v1/models`;
   bare `org/model` means local; legacy `provider/model` remains only as a
   fallback when nothing local matches.
2. A `local/...` namespace for local models instead (provider prefix stays
   as-is; breaks existing local IDs unless aliased).
3. Fail loudly on true ambiguity, naming both qualified forms.

Constraints: PiChat persists `selectedModel` strings in sessions, so any rename
needs a migration/alias. Provider names are user-defined, so the separator (not
the names) must be the reserved part.

---

## Phase checklist (tick in the status header **and** here)

- [x] 39 Model-facing context meter
- [x] 40 Descriptive runtime prompt
- [x] 41 Model-managed context verb
- [x] 42 Model-adaptive scaffolding
- [x] 43 Trust-gated project instructions
- [x] 44 Wrap-up: docs, full gates, completion
