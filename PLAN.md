# PLAN.md — Local-Model Agent-Loop Robustness (Phases 12–16)

> **Status header — update this block in every phase commit.**
>
> - Plan created: 2026-08-15
> - Phases: 12 (loop detection) → 13 (max-cap closure) → 14 (served-model check) → 15 (truncation signature) → 16 (token estimator)
> - Progress: [x] 12 [x] 13 [x] 14 [x] 15 [x] 16
> - Origin: robustness review of `atomic-agent` (a llama-server-native TS agent) against PiChat.
>   The reference snapshot lived at `/tmp/atomic-agent-inspect` — **do not depend on it; this
>   document embeds every design detail needed.**

> **Historical archive**: this file previously tracked the post-WWDC 2026 plan (phases
> 1–32 complete; 33–38 drafted but superseded by later work — structured tool-call
> parsing shipped as `Core/Agent/ToolCallParser.swift`, connection resilience evolved
> through retry phases 6/8, FoundationModels provider shipped experimental). That plan is
> retired; nothing in it is pending.

## Why these five

PiChat targets local models, which repeat tool calls, hit iteration caps silently, get
silently re-routed by proxies, and drown the model in truncated logs. Phases 12–16 close
those five gaps. They were chosen over atomic-agent's other machinery (GBNF grammar
constraining, KV slot pinning, memory/recall) because those are llama-server-native or
against PiChat's minimalism.

## Ground rules (binding for every phase)

1. Follow `AGENTS.md` exactly: TDD (red → green → refactor), no force-unwraps outside test
   fixtures, minimal comments, `@MainActor` only for ViewModels.
2. **Red first**: write the failing test, run it, confirm the specific failure (compile
   error naming the missing symbol, or the exact assertion). Only then implement.
3. Fast gate loop per phase (run from repo root):
   ```bash
   swift test --filter PiChatTests          # unit suite — must be fully green
   swiftlint --strict                        # 0 violations
   swiftformat --lint Sources                # 0 files need formatting (run `swiftformat Sources` if drift)
   ```
4. `xcodegen generate` **whenever a file is added or renamed** (the Xcode project is
   gitignored and must be regenerated; `swift test` does not need it, `xcodebuild` does).
5. Commit per phase: `git commit -m "phase N: <summary>"` **including the updated
   PLAN.md checkboxes and status header**, then `git push origin main`.
6. The full `xcodebuild test` gate runs ONCE at the end (phase 16 wrap-up), not per phase:
   the integration suites stream live models from the 5801 proxy (~50 min) and carry
   **known pre-existing failures** (17 as of 2026-08-14: Qwen reasoning-channel flakiness,
   `RealMCPUITests` expecting a `vikunja` server entry, catalog-model live variance).
   These were verified identical on a pre-change baseline — do not chase them.
7. Known flake: `Session directory isolation` occasionally fails when the whole unit suite
   runs in parallel; it passes in isolation and on rerun. Rerun before investigating.

## Resume protocol (cold start — an agent with no memory of prior sessions)

1. `cd /Volumes/EnvoyUltra/Programming/Swift/PiChat && git status && git log --oneline -8`.
2. Read this PLAN.md top to bottom. Cross-check the status header + checkboxes against
   `git log` (each completed phase is one pushed commit `phase N: …`).
3. Find the first unchecked phase. Read its spec below **and** the current state of every
   file it lists (line numbers in this plan are advisory; locate code by the quoted
   signatures). If an earlier phase is half-done (working tree dirty, unpushed commit),
   finish or repair it first: run the fast gate loop, fix, commit, push.
4. Execute the phase spec exactly: tests first, then implementation, then gates, then
   commit + push with PLAN.md updated.
5. If a spec step conflicts with the code you find (the codebase moved on), trust the
   code, adapt minimally, and record the deviation in the phase's commit message.

---

## Phase 12 — Graduated loop detection (flagship) `[x]`

**Goal.** Replace the hard-stop duplicate-tool-call guard with a graduated
warn → veto → breaker tracker, so a local model that re-emits the same call gets
steered back on track instead of killing the run.

**Files.**
- NEW `Sources/PiChat/Agent/ToolLoopTracker.swift`
- NEW `Tests/PiChatTests/AgentTests/ToolLoopTrackerTests.swift`
- MODIFY `Sources/PiChat/Agent/Config.swift` (AgentConfig fields)
- MODIFY `Sources/PiChat/Agent/Agent.swift` (runLoop integration; removes
  `previousToolCallSignature`)
- MODIFY `Tests/PiChatTests/AgentTests/AgentTests.swift` (update pinned duplicate-guard test)

**Design (self-contained).**

`ToolLoopTracker` — a `Sendable` struct owned per-`runLoop` (created once before the
turn loop, where `previousToolCallSignature` is declared today):

```swift
public struct ToolLoopObservation: Sendable, Equatable {
    public enum Level: String, Sendable { case warn, veto, breaker }
    public let level: Level
    public let tool: String
    public let count: Int              // consecutive-occurrence count for this signature
    public let warningKey: String      // "<tool>|<argumentsJSON>" — dedup key for notices
}

public struct ToolLoopTracker: Sendable {
    public init(warnThreshold: Int = 2, vetoThreshold: Int = 3, breakerVetoStreak: Int = 2)
    public mutating func observe(calls: [ToolCall]) -> [ToolLoopObservation]
    public mutating func recordExecuted(_ call: ToolCall)   // resets veto streak for that signature
    // Returns the breaker observation when this veto reaches breakerVetoStreak; nil otherwise.
    public mutating func recordVetoed(_ call: ToolCall) -> ToolLoopObservation?
    public mutating func shouldEmitWarning(key: String, count: Int) -> Bool  // dedup: same key emits once per count
}
```

Semantics:
- **Signature key**: `"\(name)\u{1F}\(argumentsJSON)"` — identical shape to today's
  `currentToolCallSignature` element, applied per-call (not per-turn-array).
- **Streak counting**: `observe` increments the consecutive count for each observed
  call's key and resets all *other* keys' consecutive counts. First occurrence = 1.
- **Levels** (defaults warn=2, veto=3, breaker=vetoStreak≥2):
  - count ≥ warnThreshold → `.warn` (call still executes)
  - count ≥ vetoThreshold → `.veto` (call is refused; see integration)
  - `recordVetoed(call)` increments that key's veto streak; when the streak reaches
    `breakerVetoStreak` it returns a `.breaker` observation (non-nil) — the caller ends
    the run gracefully. `recordExecuted(call)` resets the key's veto streak (and its
    consecutive count is already reset by the interleaving `observe` of other calls).
- `observe` returns at most one observation per call, highest level wins.
- Any threshold ≤ 1 disables that stage (emit nothing for it).

**AgentConfig additions** (with defaults so all existing call sites compile):
```swift
public var loopWarnThreshold: Int        // default 2
public var loopVetoThreshold: Int        // default 3
public var loopBreakerVetoStreak: Int    // default 2
```

**Agent.runLoop integration** — replace the block that today reads
`let currentToolCallSignature = allToolCalls.map { "\($0.name)\u{001F}\($0.argumentsJSON)" }`
followed by `if currentToolCallSignature == previousToolCallSignature { … return }`
and `previousToolCallSignature = currentToolCallSignature`:

1. `var loopTracker = ToolLoopTracker(...)` declared before the while loop (fed from the
   three new config fields).
2. After `parseToolCalls` yields non-empty `allToolCalls`:
   `let observations = loopTracker.observe(calls: allToolCalls)`.
3. **Warn**: for each `.warn`-level observation where
   `loopTracker.shouldEmitWarning(key:obs.warningKey, count:obs.count)` is true, inject a
   one-shot steering message via `queue.pushSteering(Message(role: .user, …))` (same
   mechanism as `checkSoftHandoff` in `Agent+LoopHelpers.swift`), text:
   `"Note: The tool \"<name>\" has now been called <N> times with identical arguments and returned the same information. Do not repeat it again. Use a different tool, different arguments, or reply with what you already have."`
   Log via `agentLog.warning`.
4. **Veto**: partition `allToolCalls` into `allowed` / `vetoed` (a call is vetoed when its
   observation level is `.veto`). The existing batch scheduling runs over `allowed` only.
   For each vetoed call:
   - Append a tool-result message (role `.tool`, `toolCallID`/`toolName` set) with text:
     `"Error: Tool call refused — this exact call was already made <N> times. Change approach: use a different tool, different arguments, or produce your final answer."`
   - Yield `.messageStart`/`.messageEnd` for it, plus
     `.toolExecutionEnd(toolCallID:toolName:result: .failure(ToolError.executionFailed(ToolApprovalDenialError(reason: …))))`
     — mirror the existing tool-approval `deny` block in `Agent.swift` for the exact
     message/event shape.
   - `loopTracker.recordVetoed(call)`; if it returns a non-nil breaker observation:
     append a final assistant message in the style of the old duplicate-guard
     message (reuse the phrase "stop here instead of repeating", include the last tool
     result summary via the existing `recentToolResults(for:)` helper), yield
     `.messageStart`/`.messageEnd`, then `return` — graceful end, session stays usable.
5. Executed calls: `loopTracker.recordExecuted(call)` once per call after its result is
   handled (after the batch loop is simplest and sufficient).
6. Delete `previousToolCallSignature` and its assignment entirely.

**Tests.**

`ToolLoopTrackerTests.swift` (pure unit):
- `no observation for first occurrence`
- `warn at second consecutive identical call`
- `veto at third consecutive identical call`
- `breaker after two consecutive vetoes of same signature`
- `streak resets when a different call intervenes` (A, A, B, A → second A is occurrence 1)
- `different arguments are different signatures`
- `shouldEmitWarning dedups by key and count`

`AgentTests.swift` — update the existing pinned test (finds `DuplicateToolLoopProvider`,
currently asserts `executedArguments.count == 1`): with defaults (warn=2, veto=3,
breaker=2) and `maxToolIterations: 4` the new sequence is:
- turn 1: occurrence 1 → executes (count 1)
- turn 2: occurrence 2 → warn steering injected, call still executes (count 2)
- turn 3: occurrence 3 → vetoed, refused tool-result appended (count stays 2)
- turn 4: occurrence 4 → vetoed again → breaker → graceful assistant close, run ends
New assertions: `executedArguments.count == 2`; a steering user message containing
"identical arguments" appears; a `.tool`-role message containing "refused" exists; the
last assistant message contains "stop here instead of repeating".

Also add one agent-level test asserting the refused call never executes (tool spy not
called for vetoed signature) and the run still emits `agentEnd` (no thrown error).

**Acceptance.** Fast gate loop green; updated + new tests passing;
`previousToolCallSignature` gone from `Agent.swift`.

**Commit.** `phase 12: graduated loop detection replaces hard-stop duplicate guard`

---

## Phase 13 — Graceful max-iteration closure `[x]`

**Goal.** When the tool-iteration cap is exhausted, always close the turn with a visible
synthetic assistant message instead of silently ending.

**Files.**
- MODIFY `Sources/PiChat/Agent/Agent.swift`
- MODIFY `Tests/PiChatTests/AgentTests/AgentTests.swift`

**Design.** `runLoop`'s `while turnIndex < config.maxToolIterations` loop can end two
ways: a `return` inside the body (early exits — leave untouched) or falling out of the
while condition (cap reached — currently silent). Add directly after the while loop:

```swift
let closure = Message(
    role: .assistant,
    content: [.text(TextContent(text:
        "Stopped: reached the maximum number of tool-call turns (\(config.maxToolIterations)) without a final answer."
    ))]
)
messages.append(closure)
trimMessagesIfNeeded()
continuation.yield(.messageStart(closure))
continuation.yield(.messageEnd(closure))
agentLog.warning("Agent.run exhausted maxToolIterations (\(config.maxToolIterations))")
```

`runLoop` currently has no code after the while — verify by reading the function tail.
Early `return` paths bypass this naturally; do not add flags.

**Tests.** Using the existing `MultiTurnToolProvider(maxTurns: 100)` (always emits tool
calls) with `AgentConfig(maxToolIterations: 3)`:
- last assistant message contains
  `"Stopped: reached the maximum number of tool-call turns (3)"`
- `agentEnd` still emitted exactly once
- negative: a run that ends with a normal text reply contains no closure text (add the
  assertion to an existing happy-path test or a new one)

**Acceptance.** Fast gate loop green.

**Commit.** `phase 13: synthetic assistant close when tool-iteration cap is exhausted`

---

## Phase 14 — Served-model verification `[x]`

**Goal.** Detect when the server actually served a different model than requested
(proxy re-routes, hot-swaps) — re-run format detection and log a loud warning instead of
silently running with wrong reasoning/tool-call semantics. (This mismatch class recently
bit the user as the "Agnes" 503 `model_not_found` incident.)

**Files.**
- MODIFY `Sources/PiChat/Provider/OpenAIResponseTypes.swift` (`CompletionChunk`)
- MODIFY `Sources/PiChat/Core/StreamEvent.swift` (new case + description)
- MODIFY `Sources/PiChat/Provider/OpenAI.swift` (capture + emit)
- MODIFY `Sources/PiChat/Agent/Agent.swift` (consume; `format` must become `var`)
- NEW `Tests/PiChatTests/ProviderTests/ServedModelTests.swift`

**Design.**
1. `CompletionChunk` (currently `struct CompletionChunk: Decodable { let choices: [ChunkChoice]?; let usage: RawUsage? }`)
   gains `let model: String?`.
2. `StreamEvent` gains `case servedModel(String)`; update its
   `CustomStringConvertible` switch with `case let .servedModel(model): "servedModel(\"\(model)\")"`.
3. `OpenAIProvider.stream`: add `var servedModel: String?` to the private
   `ChunkStreamState`; in `processChunk` set it from `chunk.model` when non-nil. Just
   before yielding the final `.done`, emit `.servedModel(served)` once if captured.
4. `Agent.runLoop` stream consumer: add `case let .servedModel(served):`. When
   `served.compare(provider.modelID, options: .caseInsensitive) != .orderedSame`:
   `agentLog.warning("Server served model \(served) but \(provider.modelID) was requested; re-detecting format config")`
   and update the loop-local format: change `let format = …` to `var format = …` and
   reassign `format = ModelFormatConfig.detect(for: served)` so subsequent turns send
   the right `thinkingEnabled`. Non-fatal; no user-visible error event.
5. Audit other `StreamEvent` consumers for exhaustive switches (`StreamEvent.description`
   is the main one; `AgentViewModel.handleEvent` uses `default: break`).

**Tests** (`ServedModelTests.swift`):
- provider-level: scripted SSE whose data chunks carry `"model":"other-model"` → stream
  yields `.servedModel("other-model")` exactly once, before `.done`
- provider-level: chunks without a model field → no `.servedModel` event
- agent-level: stub `Provider` that yields `.servedModel("z.AI/glm-4.7-flash")` then a
  tool call, capturing `options.thinkingEnabled` per call — turn 2's captured value must
  equal `ModelFormatConfig.detect(for: "z.AI/glm-4.7-flash").requiresReasoningContent`
  and differ from the requested model's (request e.g. `gemma-3-12b` — no reasoning — so
  the flip is observable). Note: the agent-level stub emits `.servedModel` directly, no
  SSE needed.

**Acceptance.** Fast gate loop green; `swift build` clean (exhaustive switches updated).

**Commit.** `phase 14: verify served model matches request and re-detect format config`

---

## Phase 15 — Error-signature tool-output truncation `[x]`

**Goal.** When a tool result must be truncated, keep the first error-marker line visible
("error signature") so failing logs / stack traces remain diagnosable for the model.

**Files.**
- MODIFY `Sources/PiChat/Tool/ToolOutputTruncator.swift`
- MODIFY the existing truncator test file (locate under `Tests/PiChatTests/ToolTests/`;
  if none exists, create `Tests/PiChatTests/ToolTests/ToolOutputTruncatorTests.swift`)

**Design.** In `truncate(_:)`, when truncation triggers (over bytes or over lines), first
extract the signature:
- markers (case-insensitive substrings): `"error:"`, `"failed:"`,
  `"traceback (most recent call last)"`, `"assertionerror"`, `"exception:"`
- signature = first non-empty line containing any marker, trimmed, capped at 180 chars,
  rendered as `"key: <line>"`
- final output when a signature exists:
  `"key: <line>\n\n" + <existing truncated body> + <existing truncation suffix>`
- when no marker is present, output must remain byte-identical to today

**Tests.**
- no markers + over-limit → unchanged behavior (existing tests pin this; keep passing)
- over-limit output containing `Traceback (most recent call last):` → result starts with
  `key: ` and contains the traceback line plus the truncation suffix
- first matching line wins when multiple markers appear
- signature capped at 180 chars
- markers match case-insensitively (`ERROR:`, `AssertionError`)

**Acceptance.** Fast gate loop green; existing truncation tests untouched and passing.

**Commit.** `phase 15: preserve error-signature line when truncating tool output`

---

## Phase 16 — Safer token estimator + final wrap-up `[x]`

**Goal.** Over-counting token estimator (fails safe against context overflow), then the
one-time full verification pass.

**Files.**
- MODIFY `Sources/PiChat/Tool/SessionCompactor.swift` (`estimateTokens`)
- MODIFY `Tests/PiChatTests/SessionCompactorTests.swift`

**Design.** Replace the body of `public func estimateTokens(_ text: String) -> Int`
(currently `text.utf8.count / 4`) with:
```swift
if text.isEmpty { return 0 }
let chars = text.utf8.count
let words = text.split(whereSeparator: \.isWhitespace).count
return max(Int((Double(chars) / 3.6).rounded(.up)), Int(Double(words) * 1.4).rounded(.up))
```
Rationale: a deterministic over-estimator (~10–15% high) is safer for budget caps than an
under-estimator; `max(chars/3.6, words×1.4)` handles dense code (few spaces) and prose
alike, and stops under-counting CJK. Verify the three call sites tolerate larger
estimates: both `SessionCompactor` compaction paths and the display meter in
`UI/AgentChatView.swift` (`usedTokens` — cosmetic). If any compaction test threshold
became unreachable because estimates grew, adjust the test's fixture size, not the
estimator.

**Tests.**
- empty string → 0
- dense no-space text: 3600 `'x'` chars → ≥ 1000 (chars arm wins)
- prose of 100 single-char words (199 chars incl. spaces) → ≥ 140 (words arm wins)
- regression guard: new estimate ≥ `utf8.count / 4` for representative samples including
  1000 CJK characters (where `/4` badly under-counts)

**Wrap-up (this phase, after the fast gates):**
1. `xcodegen generate` (project current).
2. Full gate:
   `xcodebuild test -project PiChat.xcodeproj -scheme PiChatApp -destination 'platform=macOS' -enableCodeCoverage YES -resultBundlePath /tmp/PiChat.xcresult`
   — expect the ~17 documented pre-existing live-model/MCP failures (Ground rules §6);
   anything NEW must be triaged before push.
3. `periphery scan` — no unused code.
4. Launch the built app once
   (`open <DerivedData>/Build/Products/Debug/PiChatApp.app`) and confirm the process
   stays alive ~8s.
5. Final commit `phase 16: over-counting token estimator; wrap-up gates` + push.

**Acceptance.** All gates green (modulo documented pre-existing failures), pushed.

---

## Completion — DONE 2026-08-16

All six phases complete and pushed (12: `801c845`, 13: `99188d4` + build fix `7eb2707`,
14: `61c7741`, 15: `3ec0864`, 16: final commit).

Wrap-up results:
- Unit suite 535/535 green (known parallel-run flakes documented in Ground rules §7).
- Full `xcodebuild` gate: 577 passed / 16 failed — all failures inside the documented
  live-model variance suites (Qwen/GLM reasoning channels, canonical-prompt completion,
  one empty-response run); five baseline failures now pass, three sibling tests in the
  same suites failed instead — same variance class, no new failure mode.
- Post-gate refinement (included in phase 16 commit): served-model verification gained
  prefix-stripping containment (`isSameModelIdentity`) because the 5801 proxy serves
  `OpenCode Go/minimax-m3` as `minimax-m3` — without it every prefixed local route
  re-triggered format detection. Covered by `ServedModelIdentityTests`.
- Phase 12 loop detection observed firing live (Claude repeated call → veto → guard),
  correctly accounted by the matrix tests' known-limitation table.
- `periphery scan` clean; app builds and launches.

This plan is historical — do not append new phases here without a fresh planning pass.
