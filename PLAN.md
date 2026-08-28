# PLAN.md — Thin scaffolding, deferred MCP, honest cost (Phases 29–36)

> **Status header — update this block in every phase commit.**
>
> - Plan created: 2026-08-23 (addendum 4); phases 35–36 added 2026-08-24 (addenda 5–6).
> - Phases: 29 (usage accounting) → 30 (MCP delivery + stable prefix) →
>   31 (failure economics) → 32 (sub-agent hygiene) →
>   33 (thin system prompt) → 34 (world-state fixture + docs + wrap-up) →
>   35 (calibrated context accounting + window learning) →
>   36 (provider-owned model selection)
> - Progress: [x] 29 [x] 30 [x] 31 [x] 32 [x] 33 [x] 34 [x] 35 [x] 36
> - Origin: Alier et al. 2026, *The Scaffolding Matters More Than the
>   Interface* (arXiv:2608.08654), compared against two independent
>   mappings onto this tree (session analysis + companion analysis).
>   Verdict: PiChat already sits on the winning side of the paper (pi
>   lineage, five primitives, keyword-filtered MCP, loop breaker). The
>   risk is MCP *delivery* accidentally turning us into the expensive
>   population — we currently advertise **122 tools across 7 servers**.
>
> **Historical archive**: phases 1–28 and post-28 hardening are complete
> and pushed. Specs live in `PLAN-19-28.md`. Do not re-open 1–28 unless
> a regression appears. This document is the next plan, not an append.

---

## Verdict (read this first)

The paper’s principal finding is that **the scaffolding around the model
dominates MCP vs CLI**. pi (no MCP client) was the cheapest and most
reliable scaffolding they measured (14,660 median input tokens, 4/4 in
the main matrix). PiChat is the Swift port of that design, with one
deliberate addition: an MCP client.

Do **not** grow the builtin catalog, add a Hermes `mcp_call` wrapper, or
prompt-instruct the model to prefer MCP or shell. Keep MCP for services
that have no mature CLI (Vikunja, WebDAV, custom). The work is to make
MCP *delivery* as cheap as the rest of the scaffolding, especially on
`mlx-community/Qwen3.6-27B-4bit` — the same 27B dense model whose cost
varied **139×** across scaffoldings in the paper.

Two analyses of the same paper agreed on accounting, prefix stability,
failure-cost visibility, and world-state tests. They disagreed on
whether to replace keyword filtering with a two-tool gateway. This plan
keeps the filter (no extra round-trip for a matched tool) and takes only
the inventory half of the gateway (`mcp_list` as a tool *result*, not
122 schemas in the request).

---

## How the two analyses were merged

| Idea | Session analysis | Companion analysis | This plan |
|---|---|---|---|
| Replace keyword filter with `mcp_list` + `mcp_call` | Highest-value change | Filter is already more sophisticated than Hermes; do not replace | **Keep the filter.** Add `mcp_list` only. No `mcp_call` |
| Cached-token accounting | Part of “measure schemas + cache” | Priority 1: decode `prompt_tokens_details.cached_tokens`, surface in the status row | Phase 29. Adopt the companion’s concrete decode path |
| Tool-prefix cache stability | Stable 7-schema prefix | Grow-only within a run; do it *if* cache share measures low | Phase 30. Do **not** wait on cache share — local Qwen reported 0% cache in the paper, and `ToolRegistry.allTools()` is a `Dictionary` (nondeterministic order even when the set is unchanged) |
| Inventory / “what tools?” | Dumping every schema is the eager-catalog path | Not called out | Phase 30. Inventory must not expand schemas |
| Server-prefix match dumps a whole server | Called out | Not called out | Phase 30. Prefix is a ranking boost under a cap, not insert-all |
| Failure cost | Surface loop events; do not raise `maxToolIterations` | Tag runs completed/errored/vetoed; accumulate wasted tokens | Phase 31. Both |
| Sub-agents inherit the full MCP registry and a stripped `AgentConfig` | Called out | Not mentioned | Phase 32 |
| `WorkspaceContextBuilder` injects file bodies into the system prompt | Drop it | Not mentioned | Phase 33. File bodies change after writes → prefix miss, and the model already has `read`/`grep` |
| World-state verification | Mentioned loosely | One temp-dir agent test that asserts the filesystem, not token counts | Phase 34. Adopt the companion’s scope; do not expand the live matrix |
| Cite the paper in AGENTS.md | Not emphasized | Yes | Phase 34. One short bullet, not a review |
| Remove MCP / harvest PiChat into a task-specific CLI | Explicitly no | Implicitly no | Out of scope. PiChat is the open-ended product |

---

## Current baseline (do not regress)

Recorded 2026-08-23 on `main` (`fd39edc`, clean tree).

| Area | State | Do not redo |
|---|---|---|
| Agent loop | `Agent.runLoop` — loop tracker, soft handoff, max-iter close, vision retry, mid-stream resume, per-turn compaction | Phases 12–16, 19, 28 |
| Five primitives | `read` / `grep` / `write` / `edit` / `shell` with short descriptions; `ReadTool` default 200 lines | 20, 21 |
| MCP filter | `filteredToolDefinitions` + `MCPToolKeywordIndex` — builtins always on; MCP on keyword / recent invoke / inventory | Keep the *idea*; phase 30 changes inventory + prefix + order |
| Loop tracker | warn → veto → breaker (`ToolLoopTracker`) | Keep thresholds; phase 31 only *surfaces* them |
| Compaction | Per-turn, 85% default, transcript untouched, `contextSnapshot` is model-facing | 28 + addendum 3 |
| Token badge | `current / window total` — sitting use / model window / complete transcript | Addendum 3. Phase 29 must **not** change this format; cache share goes in help/accessibility |
| Usage events | Provider emits `.usage`; Agent forwards `.usageUpdate`; **ViewModel `default: break`s it** | Phase 29 wires it |
| Tests | Unit suite green as of addendum 3 (611 / 97). Live matrix variance is documented — do not chase | Keep green |

Known non-blockers (do not chase unless a phase introduces a *new* failure):

- `refresh MCP tools rebuilds cached view model` parallel-only flake
- iMCP server unresponsive as configured
- Live-matrix catalog IDs not advertised on `:5801`; Qwen3.8-MTP empty output
- Canonical live-matrix re-verification incomplete since gemma/om- entries

---

## Findings the phases address (evidence)

Citations are signatures, not frozen line numbers. Locate by name.

### A. Usage is emitted and discarded (high)

- `RawUsage` (`OpenAIResponseTypes.swift`) decodes only `prompt_tokens` /
  `completion_tokens` / `total_tokens`. OpenAI-compatible providers
  (OpenRouter catalog routes) send `prompt_tokens_details.cached_tokens`.
- `OpenAIProvider.stream` maps `RawUsage` → `ChatUsage` without a cache
  field (`OpenAI.swift` post-stream finalization).
- `Agent.runLoop` yields `.usageUpdate` and the ViewModel ignores it
  (`handleEvent` `default: break`). The badge uses the phase-16
  character estimator, not provider usage.
- CLI `main.swift` lists `.usageUpdate` in a no-op case.
- The paper: production Claude Code sessions were **97.1% cached input**;
  output is nearly constant across scaffoldings; input (and cache share)
  is the comparison. Local Qwen reported 0% cache — zeros are a valid
  measurement, not a reason to skip the field.

### B. MCP delivery still has an eager-catalog path (high)

- Production currently loads **122 tools across 7 servers** (addendum 3).
  The paper’s expensive arm sent 44 GitHub schemas every turn.
- `asksForInventory` (`String.isToolInventoryRequest`) returns **every**
  MCP `ToolDefinition` (`Agent+Tools.swift`). Test
  `exposes MCP tools when user asks what tools are available` pins this.
  That test must change in phase 30 — it is the bug.
- Server-prefix match (`MCPToolKeywordIndex.matchingToolNames`) inserts
  every tool whose name shares the prefix (`vk` → all Vikunja tools). A
  GitHub-class server would dump ~44 schemas on one token.
- `ToolRegistry.allTools()` is `Array(tools.values)` — hash-order, so
  the serialized `tools` array is not byte-stable even when the set is
  unchanged. That busts any prefix/KV cache on its own.
- `filteredToolDefinitions` recomputes every turn of `runLoop`. A match
  that falls out of the last-8-message window (`ToolMatchContext`) can
  drop a schema mid-run and bust the prefix again.
- Empty context already hides MCP and keeps builtins (phase 26). Do not
  regress that.

### C. Failure is the expensive outcome and is invisible (medium–high)

- Paper: median failed run consumed ~2× a completed run; MCP-arm wasted
  spend 12.9% vs CLI 2.2%; Codex + Qwen 27B MCP cell was 108 calls /
  2.4M tokens. Failure *rate* was equal; failure *cost* was not.
- `ToolLoopTracker` already warn/veto/breaks. Events are log lines and
  steering messages, not `AgentEvent`s, so the timeline and badge cannot
  show a spin.
- `handleEvent` does not distinguish breaker / max-iter / error / clean
  `agentEnd`. No wasted-token accumulator exists.
- Soft handoff + max-iter close exist. Do not raise `maxToolIterations`.

### D. Sub-agents reintroduce fat scaffolding (medium)

- `SubAgentTool.execute` builds `AgentConfig(systemPrompt:temperature:
  maxTokens:)` — drops loop thresholds, compaction, stream retry
  (`SubAgentTool.swift`).
- `filteredTools = allTools.filter { subDef.tools.isEmpty || contains }`
  — an omitted `Tools:` line in AGENTS.md means **every** MCP tool plus
  builtins. Paper: sub-agent consumption is otherwise unrecorded.
- Usage from the child stream is discarded; only the final assistant
  text returns.

### E. System prompt carries eager workspace file bodies (medium)

- `ProjectContext.buildSystemPrompt` calls `WorkspaceContextBuilder`
  (`maxTokens: 500`) and appends truncated file contents. After the
  model `write`s/`edit`s, the next `send` rebuilds the system prompt
  (`AgentViewModel.send` → `buildSystemPrompt`) and the prefix changes.
- The model already has `read` and `grep`. Trust it.
- Keep the `Project folder:` line and the relative-path instruction.

### F. Capability tests trust self-report (medium)

- `NewAgentE2ETests` and the live matrix assert streamed text
  (`#expect(total > 0)`, “hello” in assistant content). The paper’s
  damning observations (agent reports success, repo unchanged) came from
  inspecting the world.
- One unit-level temp-directory fixture is enough. Do not add a live
  GitHub task or expand `RequestedModelMatrixTests`.

---

## Deliberately not in this plan

- Removing the MCP client, or adding GitHub/Playwright MCP as defaults
  (`gh` / `git` / `playwright` already exist as CLIs).
- A `mcp_call(name, arguments)` wrapper. Matched tools keep native
  schemas so local models that emit `<tool_call>` markup do not learn a
  second calling convention.
- New builtins (`find`, `ls`, browser, GitHub). Shell + grep cover them.
  Scheduler already names `find`/`ls`; do not grow the catalog to match.
- Longer tool descriptions, “prefer MCP” / “prefer shell” prompt text.
- Tool-approval UI, workspace path jail (trust-the-model).
- Harvesting PiChat into a one-task CLI (*Agents All the Way Down*).
- GBNF, KV-cache pinning at the server, a second provider protocol.
- Making the live matrix fully green (server-side variance).
- Changing the token-badge format `current / window total`.
- Session fork/branch, image paste/drop, `ChatMessage`/`Message` merge.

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
4. `xcodegen generate` if a file is added or renamed (Xcode project is
   gitignored; `swift test` does not need it, `xcodebuild` does). New
   files under `Sources/PiChat/**` and `Tests/PiChatTests/**` are picked
   up by `Package.swift` automatically.
5. Commit per phase: `git commit -m "phase N: <summary>"` **including
   this PLAN.md** (checkboxes + status header), then
   `git push origin main`.
6. Full `xcodebuild test` + `periphery scan` run **once** in phase 34,
   not per phase. Live matrix variance is documented — do not chase it.
   Any *new* unit failure is a blocker.
7. Keep diffs scoped. If a spec step conflicts with the code you find,
   trust the code, adapt minimally, and record the deviation in the
   commit message.
8. `Agent.swift` is at the type-body-length limit. New actor state and
   helpers go in `Agent+Tools.swift` / `Agent+LoopHelpers.swift` /
   `Agent+Lifecycle.swift`, not more methods on the type body.
9. Do not enable tool approval, path jails, new provider protocols, or
   extra builtins in these phases.

---

## Resume protocol (cold start)

An agent with no memory of prior sessions must:

1. `cd /Volumes/EnvoyUltra/Programming/Swift/PiChat && git status && git log --oneline -12`.
2. Read **this** PLAN.md top to bottom. Cross-check the status header +
   checkboxes against `git log` (completed phases are `phase N: …`
   commits). Do not execute from `PLAN-19-28.md`.
3. **Dirty tree check.** As of plan creation the tree was clean on
   `fd39edc`. If the tree is dirty, finish or restore that work before
   starting a new phase. `PLAN-19-28.md` is a new untracked (or newly
   added) archive — it lands in the phase-29 commit with this PLAN.md,
   not in a drive-by commit.
4. Find the first unchecked phase. Read its spec **and** the current
   state of every file it lists (search by the quoted signatures).
   If an earlier phase is half-done (dirty tree, unpushed commit),
   finish or repair it first.
5. Execute the phase spec exactly: tests first, implementation, fast
   gates, commit + push with PLAN.md updated.
6. If you are mid-phase and the session dies: the next agent starts at
   step 1. Partial work in the working tree is the resume point.

---

## Phase 29 — Cached tokens, schema count, wire usage `[x]`

**Goal.** Provider usage is decoded, forwarded, accumulated, and
visible. Cache share and schemas-per-request become measurable.

**Why.** The paper’s comparison is input tokens and cache share, and
it asks future work to report schemas per request. We currently throw
the usage event away. This phase is the instrument; it does not yet
change MCP delivery.

**Files.**
- MODIFY `Sources/PiChat/Core/Providers/ProviderTypes.swift` (`ChatUsage`)
- MODIFY `Sources/PiChat/Provider/OpenAIResponseTypes.swift` (`RawUsage`)
- MODIFY `Sources/PiChat/Provider/OpenAI.swift` (map cached tokens)
- MODIFY `Sources/PiChat/Agent/Agent.swift` (stamp `toolSchemaCount` on
  `.usageUpdate` — keep the change to the existing `.usage` case, do
  not add a new method on the type body; if that case grows, move the
  mapping into `Agent+LoopHelpers.swift` as `func stampedUsage(_:schemaCount:)`)
- MODIFY `Sources/PiChat/Core/ViewModels/AgentViewModel.swift`
  (`handleEvent(.usageUpdate)`, accumulators)
- MODIFY `Sources/PiChat/UI/AgentChatView.swift` (`tokenUsageBadge` help
  / accessibility only)
- MODIFY `Sources/PiChatCLI/main.swift` (print a one-line usage summary
  on `.agentEnd`)
- MODIFY tests: `StreamEventTests`, `OpenAIRequestBodyTests` or new
  `RawUsageTests.swift`, `AgentTests` usage case, `ViewModelTests`

**Design.**

`ChatUsage` gains two fields with defaults so existing call sites
compile:

```swift
public let cachedTokens: Int      // default 0
public let toolSchemaCount: Int   // default 0; client-stamped, not from the API
```

`RawUsage` decodes optional nested details:

```json
"usage": {
  "prompt_tokens": 1000,
  "completion_tokens": 50,
  "total_tokens": 1050,
  "prompt_tokens_details": { "cached_tokens": 900 }
}
```

Missing `prompt_tokens_details` or `cached_tokens` → `cachedTokens = 0`.
Do **not** invent Anthropic `cache_read_input_tokens` aliases in this
phase; OpenAI-compatible is the product. If 5801 sends nothing, zeros
are correct.

When Agent forwards `.usage`, stamp `toolSchemaCount` with
`filteredToolDefinitions` count from **that turn** (the `toolDefs`
local already in `runLoop`). Provider-reported `cachedTokens` pass
through.

ViewModel:

- `lastUsage: ChatUsage?`
- `sessionPromptTokens`, `sessionCachedTokens` — sum of prompt / cached
  across `.usageUpdate` events since `clear` / `restoreSession`
- `lastToolSchemaCount: Int`
- `handleEvent(.usageUpdate)` must not fall through `default`
- `clear` / `restoreSession` zero the session sums (same as
  `contextTokensUsed = 0`)

Badge: **do not change** `current / window total`. Add `.help` text
`cached N / prompt M (K%) · S schemas` when `lastUsage` is non-nil, and
an accessibility value under identifier `chat.cachedTokens`. Local
models with 0 cache still show the help line.

CLI: on `.agentEnd`, if any usage was seen this run, print
`[usage prompt=… cached=… completion=… schemas=…]` to stdout. Ignore
usage events in the per-delta switch so they do not spam.

**Tests (RED first).**

1. `RawUsage` JSON **with** `prompt_tokens_details.cached_tokens` →
   `cachedTokens == 900`.
2. `RawUsage` JSON **without** the nested object → `cachedTokens == 0`
   (must not throw).
3. `ChatUsage` Codable round-trip includes the new fields.
4. Mock provider yields `.usage` with cached tokens; Agent
   `.usageUpdate` has those tokens **and** `toolSchemaCount` equal to
   the number of definitions actually passed to `stream` (use a
   registry with 2 builtins + 1 MCP tool and a message that does not
   match the MCP tool → schema count 2, not 3). Until phase 30 the
   filter still dumps on inventory; this test should use a non-inventory
   user message and empty-ish context so MCP stays hidden (phase 26
   behavior).
5. ViewModel: after a `.usageUpdate`, `lastUsage` and session sums
   update; `clear()` zeros them.
6. Existing `StreamEventTests` / `ChatUsage` equality tests stay green
   (defaults).

**Acceptance.** Fast gates green. `handleEvent` has an explicit
`.usageUpdate` case. Badge format string unchanged. A live local stream
may show `cached=0`; that is success.

**Commit.** `phase 29: cached-token accounting and schema count`

### Phase 29 as-shipped

- `RawUsage` decodes `prompt_tokens_details.cached_tokens` (0 if absent).
- Agent stamps `toolSchemaCount` from that turn's `toolDefs.count`.
- ViewModel accumulates session prompt/cached totals; `clear`/`restoreSession` zero them.
- Badge format unchanged; cache line is `.help` + `chat.cachedTokens`.
- CLI prints `[usage prompt=… cached=… completion=… schemas=…]` on `.agentEnd`.

---

## Phase 30 — MCP delivery: list-as-result, grow-only prefix, cap `[x]`

**Goal.** The request `tools` array is small, ordered, and grow-only for
the life of an `Agent`. Inventory no longer dumps the catalog. A
whole-server prefix match no longer inserts every tool.

**Why.** This is the paper’s only stable within-protocol cost mechanism
(Hermes 7 schemas / 70k tokens vs eager 44 schemas / 217k). PiChat’s
keyword filter is the right *direction*; three holes still take the
eager path. Do **not** add `mcp_call`.

**Files.**
- ADD `Sources/PiChat/Core/Agent/Tools/MCPListTool.swift`
- MODIFY `Sources/PiChat/Agent/Agent.swift` (add `exposedMCPNames` actor
  state only — no new type-body methods)
- MODIFY `Sources/PiChat/Agent/Agent+Tools.swift` (`filteredToolDefinitions`)
- MODIFY `Sources/PiChat/Agent/Agent+Lifecycle.swift` (`reset` clears
  `exposedMCPNames`)
- MODIFY `Sources/PiChat/Agent/MCPToolKeywordIndex.swift` (prefix match
  becomes a candidate boost, not insert-all; expose a ranked candidate
  list the filter can cap)
- MODIFY `Sources/PiChat/Agent/Config.swift` (`maxMCPSchemasPerRequest`,
  default 8)
- MODIFY `Sources/PiChat/Core/Agent/Tools/ToolProtocol.swift`
  only if unrelated callers need deterministic iteration; **do not**
  use name-sort of `allTools()` as the request emission order
  (see Design)
- MODIFY `Sources/PiChat/Core/AppState.swift` (`makeAgentViewModel`
  registers `MCPListTool` when `mcpTools` is non-empty)
- MODIFY `Tests/PiChatTests/AgentTests/MCPToolFilterTests.swift`
  (inventory test **changes expectation**)
- ADD/MODIFY `Tests/PiChatTests/AgentTests/MCPToolKeywordIndexTests.swift`
- ADD tests for `MCPListTool` under `Tests/PiChatTests/ToolTests/`
- MODIFY `Tests/PiChatTests/AppStateFactoryTests.swift` if it snapshots
  registered tool names

**Design.**

Canonical builtin order (stable, documented in a test):

`read`, `grep`, `write`, `edit`, `shell`, `mcp_list`, then MCP tools
sorted by `name` ascending. `delegate_to_agent` (if present) sits with
builtins, after `mcp_list`.

That sequence is applied in `filteredToolDefinitions`' **emission**
step via a rank helper (fixed builtin rank, then MCP alphabetical).
Do **not** implement the documented order by name-sorting
`ToolRegistry.allTools()` / `definitions()` — a name sort of the
builtins is `edit`, `grep`, `mcp_list`, `read`, `shell`, `write` and
contradicts the sequence above. `allTools()` may still name-sort for
deterministic iteration of unrelated callers; the request `tools`
array is whatever `filteredToolDefinitions` emits. Pin emission order
with a test that a registry containing those six names (plus one MCP
tool) returns exactly `read, grep, write, edit, shell, mcp_list,
<mcp…>` — not alphabetical.

`mcp_list`:

- Name `mcp_list` (no `__` → treated as builtin, always in the request
  when registered).
- Description must be self-orienting so weak local models route
  inventory questions through the tool instead of answering from the
  five primitives alone. Example: `List connected MCP tools by name
  and one-line description. Call this when asked which tools or
  servers are available.`
- Empty object schema. `execute` returns a compact text inventory of
  MCP tools in the registry (`name` + first line of `description`),
  grouped by server prefix if present. Truncate with
  `ToolOutputTruncator` like every other tool. It does **not** return
  JSON schemas.
- Register only when `mcpActiveTools` is non-empty (`AppState`). CLI
  stays at the five primitives.

Filter rules, evaluated in this order:

1. Always include builtins (name does not contain `__`).
2. If `asksForInventory`: do **not** add MCP schemas. Builtins (including
   `mcp_list` if registered) only. Do **not** insert names into
   `exposedMCPNames`.
3. Candidates = exact name mention ∪ keyword matches ∪ server-prefix
   matches ∪ `recentToolNames` ∪ `exposedMCPNames`.
4. **Never drop** a name already in `exposedMCPNames` (grow-only for the
   Agent instance; `reset` clears it). This is an **exposure ratchet**:
   a long session that touches many servers can accumulate past the
   cap because already-exposed names are never dropped. That is
   accepted for prefix stability in this phase. Implementing this
   phase **must trace every `Agent.reset` call site** in the app
   lifecycle (`AgentViewModel.clear`, `restoreSession`, MCP rebuild of
   the cached VM, new-chat / factory paths) and confirm the ratchet
   actually clears when the user starts a new sitting — if a path
   keeps the same `Agent` without `reset`, say so in the commit
   message. Revisit exposure lifetime in a later plan using phase 29's
   `lastToolSchemaCount` as the observability hook (a sitting whose
   schema count only climbs is the signal).
5. Soft cap `config.maxMCPSchemasPerRequest` (default 8) on MCP names
   **in the request**. Already-exposed names may exceed the cap (never
   drop). New names are added until the cap, except **exact name
   mention in the current context always adds** even over cap (the user
   named the tool).
6. Ranking for new slots: exact name > recently invoked > strong keyword
   match > weak match. Server prefix is a boost on tools of that server,
   not a blanket insert. If 15 Vikunja tools exist and the user says
   “use vikunja”, expose at most `cap` of them, ranked.
7. After computing the set, union it into `exposedMCPNames`, then emit
   definitions in canonical order.

`filteredToolDefinitions` mutates `exposedMCPNames`. Tests that call it
twice on one Agent must expect grow-only; tests that need a clean slate
construct a new Agent (they already do).

Empty message list: builtins only (+ `mcp_list` if registered). Phase 26
guarantee stands.

**Tests (RED first).**

1. Inventory: user “What tools are available to you?” with
   `vikunja__list_projects` + `mcp_list` registered → names contain
   `mcp_list` and **do not** contain `vikunja__list_projects`. Update
   the existing test; it is supposed to go red, then green.
2. `mcp_list.execute` output contains `vikunja__list_projects` and its
   description, not a JSON schema dump. `mcp_list.definition.description`
   contains `Call this when asked which tools or servers are available`
   (or the same instruction in those words).
3. Grow-only: first call with a vikunja mention exposes `vk__create_task`;
   second call on the **same** Agent with an unrelated user message still
   includes `vk__create_task`.
4. `reset` then unrelated message does **not** include it.
5. Cap: 12 MCP tools on prefix `vk`, user “use vikunja”,
   `maxMCPSchemasPerRequest = 8` → at most 8 `vk__*` schemas, all
   `vk__*`, none from another server.
6. Exact mention over cap: 12 tools already exposed (or cap 1 with 1
   exposed) + user names `vk__tool_12` → that name is present.
7. Byte-stable order: two `filteredToolDefinitions` calls with the same
   messages return equal `[ToolDefinition]` arrays (not just equal sets).
   `JSONEncoder` of `OpenAIRequestBody.tools` is identical bytes.
8. Canonical emission order: a registry with `write`, `read`, `mcp_list`,
   `shell`, `edit`, `grep`, and `vk__list` (unrelated user message, so
   MCP hidden) emits `read, grep, write, edit, shell, mcp_list` — not
   alphabetical (`edit, grep, mcp_list, read, shell, write`).
9. Empty context still returns builtins; image-only / empty list does
   not return `[]`.
10. Keyword tests that pin “vikunja mention exposes `vk__create_task`
    and not `files__read_file`” stay valid (one tool per server, under
    cap).

**Acceptance.** Fast gates green. A Settings pane with 122 tools no
longer implies 122 schemas per request. Asking “what tools do you
have?” in a unit test does not put those 122 names in `toolDefs`.
Commit message notes which app-lifecycle paths call `Agent.reset`
(and any path that reuses an Agent without clearing `exposedMCPNames`).

**Commit.** `phase 30: deferred MCP catalog and stable tool prefix`

### Phase 30 as-shipped

- `mcp_list` registered in `makeAgentViewModel` when MCP tools exist; description
  includes the self-orienting call instruction.
- Emission order comes from `rankToolDefinitions`, not `allTools()` name-sort.
- `Agent.exposedMCPNames` grow-only; `Agent.reset` clears it.
- **Reset call sites:** `AgentViewModel.clear` and `restoreSession` both
  `enqueueReset` → `agent.reset`. MCP/tool rebuilds (`rebuildAgentViewModel`,
  `SessionService.rebuildViewModel`) construct a **new** Agent then
  `restoreSession`, so the ratchet clears. New-chat / factory paths construct a
  new Agent. **Same sitting:** `send()` reuses the Agent without reset — the
  ratchet holds across user turns until clear/restore/rebuild (intended).

---

## Phase 31 — Failure economics: run outcome + loop events `[x]`

**Goal.** A run that delivered nothing is visible as cost, not just a
log line. Loop warn/veto/breaker are first-class events.

**Why.** The paper separates completion from cost and shows that failed
runs spend more than successful ones. The tracker already stops the
Codex-shaped 108-call spiral; the product cannot see it.

**Files.**
- MODIFY `Sources/PiChat/Agent/Event.swift`
- MODIFY `Sources/PiChat/Agent/Agent+LoopHelpers.swift` (`applyLoopDetection`)
- MODIFY `Sources/PiChat/Agent/Agent+Lifecycle.swift` / `runLoop` end
  paths (max-iter, breaker, error, clean end)
- MODIFY `Sources/PiChat/Core/Models/AgentTimeline.swift`
- MODIFY `Sources/PiChat/UI/AgentTimelineViews.swift` (render the new
  entry; keep it quiet — one caption line)
- MODIFY `Sources/PiChat/Core/ViewModels/AgentViewModel.swift`
- MODIFY `Tests/PiChatTests/AgentTests/ToolLoopTrackerTests.swift`
  and `ToolExecutionEventTests.swift` / `AgentTimelineTests.swift`
  / `ViewModelTests.swift`

**Design.**

New events (framework, no SwiftUI):

```swift
case loopObservation(ToolLoopObservation)
case runEnd(RunOutcome)
```

```swift
public struct RunOutcome: Sendable, Equatable {
    public enum Kind: String, Sendable { case completed, maxIterations, loopBreaker, error, aborted }
    public let kind: Kind
    public let promptTokens: Int
    public let cachedTokens: Int
    public let toolSchemaCount: Int
}
```

Emit `loopObservation` for warn / veto / breaker in
`applyLoopDetection` (in addition to existing steering / refusal /
breaker assistant message). Do not change thresholds.

Emit `runEnd` exactly once per `runLoop` exit:

| Exit | Kind |
|---|---|
| Clean `agentEnd` after an assistant final (no tool calls) | `.completed` |
| `maxToolIterations` synthetic close | `.maxIterations` |
| Loop breaker `return nil` from `applyLoopDetection` | `.loopBreaker` |
| `.error` / thrown | `.error` |
| abort / cancel | `.aborted` |

`promptTokens` and `cachedTokens` on `RunOutcome` are the **sum** of
`.usageUpdate` values seen this run (phase 29) — those are additive
spend. `toolSchemaCount` is **not** additive: it is per-request
configuration. Use the **max** (or last, if max is inconvenient) schema
count observed this run, not the sum. A three-turn run that sent 6, 7,
then 8 schemas is `toolSchemaCount == 8`, not 21. If the provider sent
no usage, all three fields are zeros.

ViewModel:

- `lastRunOutcome: RunOutcome?`
- `wastedPromptTokens: Int` — add `promptTokens` when `kind` is
  `maxIterations`, `loopBreaker`, or `error` (not `aborted` — user
  asked to stop; not `completed`)
- `clear` / `restoreSession` zero wasted + last outcome
- Timeline: new `AgentTimelineEntry.loop(id:level:tool:count:)` rendered
  as a secondary caption (`loop warn read ×2`). Do not invent a banner.

CLI: print `[run loopBreaker prompt=…]` on non-completed `runEnd`.

**Tests (RED first).**

1. Repeated identical tool calls at veto threshold emit
   `.loopObservation` with `.veto` (in addition to the refused tool
   result). Breaker emits `.loopObservation` `.breaker` and `.runEnd`
   `.loopBreaker`.
2. Max-iter path emits `.runEnd` `.maxIterations`.
3. Clean stop emits `.runEnd` `.completed`.
4. ViewModel: a `.runEnd` `.loopBreaker` with `promptTokens: 100`
   increments `wastedPromptTokens` by 100; `.completed` does not.
   `toolSchemaCount` on a run that saw usage updates of 6 then 8 schemas
   is 8, not 14.
5. Timeline builder includes a `.loop` entry when the observation is
   passed in **or** when the assistant/tool messages already encode the
   refusal — pick one source (prefer the event, stored on the ViewModel
   as `recentLoopObservations` for the in-flight run) so the UI does
   not require persistence of a new message role.
6. Existing loop-threshold tests stay green (behavior of warn/veto/
   breaker is unchanged).

Keep the timeline change small. If wiring a new entry through
`AgentTimelineBuilder.build` requires an extra parameter, add
`loopObservations: [ToolLoopObservation] = []` rather than overloading
`lastError`.

**Acceptance.** Fast gates green. A veto/breaker run is visible in the
timeline and `wastedPromptTokens` without changing loop policy.

**Commit.** `phase 31: run outcome and loop events`

---

## Phase 32 — Sub-agent hygiene `[x]`

**Goal.** A sub-agent is a thin clone of the parent: same loop/compaction
policy, builtin tools unless the definition names more, usage rolled up.

**Why.** Empty `Tools:` currently means the full MCP registry. Child
config drops the loop breaker. Child usage is invisible. All three
contradict the paper and phase 19’s cancel path.

**Files.**
- MODIFY `Sources/PiChat/Agent/SubAgentTool.swift`
- MODIFY `Sources/PiChat/Agent/Config.swift` only if a helper is cleaner
  than copying fields inline
- MODIFY `Tests/PiChatTests/SubAgentTests.swift`

**Design.**

Tool set:

- `subDef.tools.isEmpty` → builtins only: names that do **not** contain
  `__`, excluding `mcp_list` and `delegate_to_agent` (no nested
  delegation unless named).
- Non-empty `Tools:` list → those names only (including an MCP name if
  explicitly listed). Unknown names are skipped, not an error.

Config copied from `parentConfig`: `maxToolIterations`,
`softHandoffThreshold`, `softHandoffMinCap`, `loopWarnThreshold`,
`loopVetoThreshold`, `loopBreakerVetoStreak`, `compactionEnabled`,
`compactionTokenThreshold`, `contextWindow`,
`compactionTriggerFraction`, `streamRetryPolicy`,
`maxConcurrentTools`, `maxMCPSchemasPerRequest`. Child keeps its own
`systemPrompt` / `temperature` / `maxTokens` as today.

Usage: sum child `.usageUpdate` events; append a one-line suffix to the
returned string only if the sum is non-zero, e.g.
`\n[sub-agent usage prompt=… cached=…]`. Do **not** invent a new parent
event in this phase (phase 31 already has `usageUpdate` on the parent
for the parent’s own turns). Optional: yield parent `.usageUpdate` with
the child’s totals — only if a test wants it and it does not double-count
the status badge. Prefer the suffix; keep the parent badge about the
parent stream.

**Tests (RED first).**

1. Definition with `tools: []` and a registry of `read` +
   `vk__list` → child `stream` is invoked with tool names that contain
   `read` and do not contain `vk__list`. Inspect via a recording
   provider (capture `tools` passed to `stream`).
2. Definition with `tools: ["vk__list"]` → child sees `vk__list`, not
   `read`.
3. Child config `loopVetoThreshold` equals parent (set parent to 9 so
   the default-8 would fail the assertion).
4. Recording provider emits `.usage`; parent tool result contains
   `prompt=` from that usage.
5. Existing `execute with valid agent returns response` stays green.

**Acceptance.** Fast gates green. Omitting `Tools:` in AGENTS.md is a
narrow sub-agent, not a hidden MCP dump.

**Commit.** `phase 32: sub-agent inherits thin tools and loop policy`

---

## Phase 33 — Thin, stable system prompt `[x]`

**Goal.** `ProjectContext.buildSystemPrompt` injects the project path
and the relative-path instruction, not file bodies.

**Why.** File snippets are eager context the model can `read`. They also
change after `write`/`edit`, so the system-prompt prefix is unstable
across turns of the same session (`AgentViewModel.send` rebuilds it
every time).

**Files.**
- MODIFY `Sources/PiChat/Core/Models/ProjectContext.swift`
- MODIFY `Tests/PiChatTests/ProjectContextTests.swift`
- MODIFY `Tests/PiChatTests/AppStateFactoryTests.swift` if it expects
  README bodies in the rendered prompt
- Do **not** delete `WorkspaceContextBuilder` in this phase (tests still
  cover it). Phase 34 periphery decides.

**Design.**

`buildSystemPrompt` keeps:

```
\(base)

Project folder: \(normalizedPath)
All read, write, edit, and shell tools use this as the working directory. \
Pass filenames relative to the project folder (e.g. "src/Foo.swift"), or use absolute paths.
```

Remove the `WorkspaceContextBuilder` call and the appended file dump.
Missing directory still includes the path line (existing test). `nil`
project path still returns `base` unchanged.

**Tests (RED first).**

1. Rewrite `build system prompt includes workspace context`: still
   contains `Project folder:` and `README.md` must **not** be required;
   assert `This is the README` is **absent**. That is the red.
2. Missing directory / nil path tests unchanged.
3. **Required** stability: two `buildSystemPrompt` calls on the same
   `projectPath` return **equal** strings after mutating a file in that
   directory (write or overwrite README/body between the calls). The
   prompt must not depend on workspace file contents.

**Acceptance.** Fast gates green. `WorkspaceContextTests` still pass
(the builder is unused by production, still unit-tested).

**Commit.** `phase 33: system prompt is path-only`

---

## Phase 34 — World-state fixture, docs, wrap-up gates `[x]`

**Goal.** One agent test that inspects the filesystem, a one-bullet
citation in AGENTS.md, dead-code sweep, full gates recorded here.

**Why.** The paper’s method — and the companion analysis’s scoped
ask — is to verify the world, not the closing paragraph. Wrap-up is
where periphery is allowed to delete `WorkspaceContextBuilder` if
nothing production-side references it.

**Files.**
- ADD `Tests/PiChatTests/WorldStateVerificationTests.swift`
- MODIFY `AGENTS.md` (philosophy or architecture rules — one bullet)
- Possibly DELETE `Sources/PiChat/Context/WorkspaceContextBuilder.swift`
  and `Tests/PiChatTests/ContextTests/WorkspaceContextTests.swift`
  **only if** `periphery scan` reports the builder unused after phase 33
- MODIFY this PLAN.md (completion section)
- `README.md` only if a sentence about MCP inventory is now wrong

**Design.**

World-state tests (unit, mock provider, **no** 5801):

1. **Tool actually writes.** Temp directory + `WriteTool(workingDirectory:)`.
   Scripted provider: one turn with a `write` tool call (`filePath` /
   `contents`), then stop. After `agent.run` completes, assert
   `FileManager` sees the file and the contents match. Do **not** assert
   on assistant text.
2. **Self-report is not completion.** Same fixture, provider emits only
   assistant text `"Done. hello.txt written."` and no tool calls. Assert
   the file does **not** exist. This pins the evaluation rule for any
   future matrix work: inspect the world.

Do not hit the network. Do not add a GitHub MCP fixture.

AGENTS.md — add under Philosophy, not a new section:

```
MCP catalogues are delivered on demand (keyword filter + mcp_list), never
eagerly. External evidence: Alier et al. 2026 (arXiv:2608.08654) — scaffolding
cost dominates MCP vs CLI; eager catalogues were 3× on-demand delivery.
```

If that disagrees with a later detector/test, the code wins (same rule
as phase 26).

**Wrap-up commands (this phase, after fast gates):**

```bash
xcodegen generate

swiftlint --strict
swiftformat --lint Sources
periphery scan

xcodebuild test \
  -project PiChat.xcodeproj \
  -scheme PiChat \
  -destination 'platform=macOS' \
  -enableCodeCoverage YES \
  -resultBundlePath /tmp/PiChat.xcresult
```

Expect the documented live-model/MCP failures. Anything **new** in
`PiChatTests` is a blocker. Launch the app once and confirm it stays up
~8 s.

Update this PLAN.md: mark phase 34 `[x]`, write a short Completion
section with gate numbers.

**Tests.** The two world-state cases above. `PackageManifestTests` /
README only if a string they pin changed.

**Acceptance.** Fast gates green. `periphery scan` clean (or only
documented ignores). Full xcodebuild run recorded below. World-state
tests fail if `WriteTool` is stubbed to return `"ok"` without touching
disk.

**Commit.** `phase 34: world-state fixture, paper citation, wrap-up gates`

### Completion (2026-08-23)

Phases 29–34 are done. Fast gates are green. Live matrix was not re-run
(documented variance / hang from PLAN-19-28); unit suite is the blocker.

| Gate | Result |
|---|---|
| `xcodegen generate` | created `PiChat.xcodeproj` |
| `swiftformat --lint Sources` | clean |
| `swiftlint --strict` | 0 violations |
| `periphery scan` | no unused code. `WorkspaceContextBuilder` kept (`retain_public: true`; still covered by `WorkspaceContextTests`) |
| `swift test --filter PiChatTests` | **649 tests / 103 suites** passed |
| `xcodebuild test` `-only-testing:PiChatUnitTests` | **TEST SUCCEEDED** (649 / 103, 21.2 s) → `/tmp/PiChat.xcresult` |
| App launch | Debug `PiChat.app` stayed up 8 s (`pgrep` saw the process), then quit |

**Not deleted:** `WorkspaceContextBuilder` — public API, periphery
`retain_public` does not flag it; unit tests still cover the builder.

---

## Phase 35 — Honest window: calibrated accounting, clamp, window learning `[x]`

**Goal.** A session can no longer 400 against the context window: the
estimate counts what is actually sent, is calibrated against provider
usage, is clamped before every request, and learns the server's true
limit from a rejection instead of dying.

**Why.** A DGX Spark run failed at exactly one token over
(65,536 window − 8,192 reserved = 57,344 input ceiling; the request
carried 57,345). The reserve fix from PLAN-19-28 covered the output
side; three input-side holes remained:

1. `estimateTokens(contentText)` misses assistant tool-call arguments —
   where `write`/`edit` file bodies live — plus injected system prompt,
   tool schemas, and framing. JSON-dense arguments tokenize ~2.5-3
   chars/token vs the 3.6 assumption, so real usage outran the cushion.
2. `resolvedContextWindow` trusts catalog context lengths, which
   advertise model *capability* (131072) while the runtime enforces a
   smaller KV cache (65536).
3. No hard guarantee: compaction preserves the last 6 messages verbatim,
   so an oversized tail (tool results capped at 1 MB / 2,000 lines —
   ~250k tokens) made compaction a no-op and the request went out anyway.

**Design (as implemented).**

- `Message.estimatedTokens` — text + thinking + tool-call arguments
  (`encodeToolCallArguments`) + 1,100/image. The compactor and clamp
  both use it; `contentText` remains display-only.
- `SessionCompactor` gains `requestOverheadTokens` (system prompt
  injection + `lastRequestSchemaCount × 100` schemas + 32 framing) and
  `calibrationFactor`.
- `Agent.tokenCalibration` — EMA (α 0.5, clamped 0.5–3.0) of provider
  `prompt_tokens` ÷ predicted request tokens, updated on every `.usage`.
  The badge (`refreshContextTokensUsed`) applies it too.
- `ContextClamp.clamped(_:toBudget:)` (`Tool/ContextBudget.swift`) —
  pre-flight degradation after compaction when the calibrated estimate
  still exceeds window − reserve − 5% headroom: elide pre-tail tool-call
  arguments (id/name survive so pairing holds), then floor-truncate tool
  results (400 chars), then text blocks (2,000 chars; system and newest
  message verbatim). Model-facing only, via `.messagesReplaced`.
- `parseContextLengthLimit(_:)` — regex over the rejection text
  (`context (length|window)\D{0,24}(\d+)`, case-insensitive); DGX and
  OpenAI phrasings both parse.
- Recovery: on a context-length error (stream-event or thrown), adopt
  the parsed limit as `learnedContextWindow` (overriding the catalog),
  yield `.contextWindowLearned`, force-compaction + clamp, retry **once**
  per run; the error banner is suppressed for the recoverable first
  failure. A second failure surfaces normally. `RetryClassifier` already
  treats overflow as non-retryable, so the two policies cannot fight.
- Persistence: `AgentSession.learnedContextWindow` → `SessionData`
  (encodeIfPresent) → `restoreSession(learnedContextWindow:)`; the
  ViewModel overlays `min(contextWindow, learned)` into every send.
  Chat Settings shows the effective window ("server-reported" when
  learned). CLI prints `[context window learned: N tokens]`.

**Tests.** `Tests/PiChatTests/AgentTests/ContextAccountingTests.swift`
(14): estimate basis (write args, images), overhead + calibration
trigger, agent calibration from usage, clamp passes (elide / tail
truncation / no-op) plus a run-level size bound, parser (DGX + OpenAI +
negatives), learn-and-retry-once (events, request count, learned
window), non-context errors still fail, single-retry bound, session
round-trip. Full suite: 666 tests / 105 suites green; swiftlint
`--strict` and swiftformat clean.

**Deviations from the approved spec.** None of substance: the retry for
event-delivered errors continues the outer turn loop (vision-retry
precedent) while the thrown-path retry continues the stream loop; the
error-banner suppression for the recoverable first failure is an
addition the spec implied but did not state.

**Commit.** `phase 35: calibrated context accounting and window learning`

---

## Phase 36 — Provider-owned model selection `[x]`

**Goal.** Selecting a model always selects its serving provider too, even
when model IDs overlap across local, LAN, and remote endpoints.

**Why.** The picker flattened local models across provider profiles, which
discarded the identity needed to route a selected DGX Spark model. Provider
switching and model switching were separate UI mutations, so cache rebuilds
and persistence could observe an intermediate provider/model pair.

**Design (as implemented).**

- `ModelCatalogSnapshot.localGroups` retains each profile's local catalog;
  the picker presents both local and remote models under their serving
  provider and passes that identity into resolution.
- `AppState.selectModel(_:providerID:for:)` atomically updates the selected
  session model and provider, global provider selection, cached agent view
  model, defaults, and persisted session.
- The provider-detail model list uses the same atomic path. Model switching
  is unavailable while a response streams, avoiding a stale view model write
  after selection.

**Tests.** The selector regression creates a DGX Spark profile and verifies
the selected model/provider pair in the session, provider service, rebuilt
agent view model, and persisted `SessionData`. Aggregation coverage verifies
local provider groups retain duplicate model ownership. Release gates:
`swiftlint --strict`, `swiftformat --lint Sources`, and `periphery scan`
are clean; `PiChatUnitTests` passed 674 tests across 106 suites with coverage
at `/tmp/PiChat-v0.2.3-unit.xcresult`.

**Commit.** `phase 36: make model selection provider-owned`

---

## Phase 37 — CLI streaming output `[x]`

**Goal.** Render each streamed assistant response once in the command-line
client and exit cleanly when standard input closes.

**Why.** Agent stream events carry complete message snapshots. The CLI printed
every snapshot verbatim, duplicating all prior text as a response grew, and
continued its run loop after EOF despite advertising Ctrl-D as an exit path.

**Design (as implemented).** A framework-owned accumulator derives appended
text and thinking content per assistant message. The CLI uses it for start,
update, and end events, then clears the snapshot at completion. Its input task
now exits successfully after `readLine()` reaches EOF.

**Tests.** `MessageSnapshotDeltaAccumulatorTests` covers both successive
snapshots and reset-before-retry behavior. A DGX Spark smoke test using
`qwen3.8-27b` confirmed non-duplicated output and process exit at EOF.

---

## Phase 38 — Session-derived new-session selection `[x]`

**Goal.** A new session retains the active session's valid provider and model
pair rather than resolving only a global default provider.

**Why.** Opening a new session from DGX Spark could retain its Qwen model ID
but route it to localhost when global last-used state was stale.

**Design (as implemented).** `AppState` resolves the active session's valid
provider and model before publishing the new session. `SessionService` assigns
both fields before selection; absent or stale session configuration still uses
the established global fallback.

**Tests.** `AppStateFactoryTests` creates a DGX Spark/Qwen session while the
global selection points to localhost, then verifies the new session, global
selection, and persisted session retain the DGX provider/model pair.

**Commit.** `phase 38: preserve active session model selection`

---

## Future plans (do not start unless this plan is complete)

| Idea | Why later |
|---|---|
| Hermes-style `mcp_call` wrapper | Extra calling convention; local XML models already struggle |
| Prompt-prefix / KV cache at the 5801 proxy | Server feature, not the client; phase 29 tells us whether hosted cache share is real |
| Cap exposed MCP names with a Settings slider | 8 is a constant until we have usage data |
| Revisit MCP exposure lifetime (ratchet vs per-turn) | Phase 30 accepts grow-only for prefix stability; use `lastToolSchemaCount` (phase 29) to see if long sittings only climb |
| Live GitHub-style world-state matrix | Needs a fixture repo and credentials isolation (paper §2.4) |
| Merge `ChatMessage` + `Message` | High-risk persistence; listed in PLAN-19-28 |
| Session fork, image paste, tool-approval UI, path jail | Unchanged from PLAN-19-28 |

---

## Phase checklist (tick in the status header **and** here)

- [x] 29 Cached-token accounting and schema count
- [x] 30 Deferred MCP catalog and stable tool prefix
- [x] 31 Run outcome and loop events
- [x] 32 Sub-agent inherits thin tools and loop policy
- [x] 33 System prompt is path-only
- [x] 34 World-state fixture, paper citation, wrap-up gates
- [x] 35 Calibrated context accounting and window learning
- [x] 36 Provider-owned model selection
- [x] 37 CLI streaming output
- [x] 38 Session-derived new-session selection
