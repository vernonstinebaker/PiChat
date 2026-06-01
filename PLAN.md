# PiChat Robustness Plan: Parity with pi_agent_rust

## Executive Summary

PiChat (10,907 src lines, 9,014 test lines) is architecturally sound but lacks
several robustness features present in pi_agent_rust (368,651 src lines, 117 source files).
This plan closes every critical gap via TDD phases. Each phase is self-contained:
write failing test → implement → verify → commit.

---

## Gap Analysis

### CRITICAL GAPS (must fix)

| # | Gap | pi_agent_rust | PiChat | Risk |
|---|-----|--------------|--------|------|
| 1 | **Tool effects scheduling** | `ToolEffectBatch` plan groups compatible tools for parallel execution; incompatible tools serialized with barrier reasons | `ToolScheduler` exists but `Agent.runLoop` ignores it — runs ALL tools unconditionally in parallel via `withTaskGroup` | Writes to same file can race; `bash` + `write` can corrupt state |
| 2 | **Tool abort awareness** | Tool execution checks `AbortSignal` per-batch; aborted tools get "Tool execution aborted" result | `withTaskGroup` has no abort check; tools run to completion even if agent is aborted | Wasted work; can't cancel expensive shell commands |
| 3 | **Tool output size limits** | `DEFAULT_MAX_LINES=2000`, `DEFAULT_MAX_BYTES=1MB`, `READ_TOOL_MAX_BYTES=100MB`, `BASH_FILE_LIMIT_BYTES=1GB` | No truncation in `ToolOutputCache` or tool results; unbounded memory growth | OOM on large file reads or verbose shell output |
| 4 | **Message history bounds** | `MAX_AGENT_MESSAGES=10,000` with oldest-message eviction | No limit on `messages` array | Memory exhaustion in long sessions |
| 5 | **Queue overflow logging** | `tracing::warn!` when steering/follow-up queues hit `MAX_*_QUEUE_SIZE` and drop oldest | Silent drop when `capacity` exceeded | Silent data loss; no observability |
| 6 | **Concurrent tool parallelism cap** | `compatible_tool_parallelism_limit()` clamps to `MIN=8..MAX=64` based on host CPUs | Unbounded `withTaskGroup` — all tools run simultaneously | Thread pool exhaustion; contention on I/O-bound tools |
| 7 | **Tool output artifact redaction** | Large tool outputs get artifact metadata + spillover handling | No redaction; raw content stored in messages | Context window overflow; token waste |

### HIGH-PRIORITY GAPS

| # | Gap | pi_agent_rust | PiChat | Impact |
|---|-----|--------------|--------|--------|
| 8 | **Tool approval gate** | `ToolApprovalHandler` callback + `ToolApprovalRequest`/`ToolApprovalDecision` | No approval mechanism | Cannot gate dangerous tools (e.g. `bash rm -rf`) |
| 9 | **HTTP request timeout** | Provider-aware defaults: 60s remote, 600s local; env override `PI_HTTP_REQUEST_TIMEOUT_SECS` | Uses URLSession defaults; no provider-aware timeouts | Local MLX inference can time out on cold start |
| 10 | **Rich error taxonomy** | `Error::Provider{provider,message}`, `Error::Tool{tool,message}`, `AuthDiagnosticCode` with remediation | Generic `Error` enum with 5 cases | Poor error UX; no actionable diagnostics |
| 11 | **Stream partial recovery** | If stream ends without `Done` event, partial message is preserved with error state | Stream error propagates; partial content lost | User loses partially streamed responses |
| 12 | **Provider-aware context building** | `Context` uses `Cow` to avoid cloning message history when no mutation needed | `requestMessages` cloned every turn | Unnecessary memory allocation per turn |

### MEDIUM-PRIORITY GAPS

| # | Gap | pi_agent_rust | PiChat | Impact |
|---|---|-----|--------------|--------|--------|
| 13 | **Extension system** | Full extension manager with lifecycle hooks, JS/WASM runtime, capability security | No extension system | Cannot extend agent behavior externally |
| 14 | **VCR recording** | `VcrRecorder` captures HTTP requests for replay in tests | No VCR; integration tests hit real APIs | Flaky tests; no deterministic replay |
| 15 | **Semantic context bundle** | Injects workspace-aware context into prompts | No semantic context injection | Less intelligent context selection |
| 16 | **Tool execution events** | `ToolExecutionUpdate` with partial results during execution | Only `toolExecutionStart`/`toolExecutionEnd` | No streaming tool progress in UI |

---

## Implementation Phases

### Phase 1: Tool Effects Scheduling (CRITICAL)

**Problem**: `Agent.runLoop` runs all tools in parallel unconditionally. Two `write`
tools editing the same file will race. `bash` + `write` can corrupt state.

**TDD Steps**:

```
RED:  Write test toolA (write effect) + toolB (write effect)
      Assert: planBatches returns [[toolA], [toolB]] (serialized)

GREEN: Implement ToolScheduler.planBatches in Agent.runLoop:
       - Replace `withTaskGroup` over allToolCalls with batched execution
       - Each batch runs tools in parallel via TaskGroup
       - Batches run sequentially

RED:  Write test: toolA (read) + toolB (read) + toolC (write)
      Assert: planBatches returns [[toolA, toolB], toolC]

GREEN: Verify ToolEffects.compatible logic is correct

RED:  Write test: toolA (write) + toolB (process) + toolC (read)
      Assert: planBatches returns [[toolA], [toolB], [toolC]]

GREEN: Confirm barrier logic works

RED:  Write test: toolA (read) + toolB (network) + toolC (read)
      Assert: planBatches returns [[toolA, toolB, toolC]] (all parallel)

GREEN: Verify network effects are parallel-safe
```

**Files to modify**:
- `Sources/PiChat/Agent/Agent.swift` (runLoop tool execution section)
- `Sources/PiChat/Tool/Scheduler.swift` (verify planBatches logic)
- `Tests/PiChatTests/ToolTests/SchedulerTests.swift` (new tests)

---

### Phase 2: Tool Abort Awareness (CRITICAL)

**Problem**: Tools run to completion even when agent is aborted. No way to cancel
expensive shell commands or file operations mid-flight.

**TDD Steps**:

```
RED:  Write test: agent with abort signal fires after tool starts
      Assert: tool receives cancellation; result is "Tool execution aborted"

GREEN: Modify Agent.runLoop:
       - Pass abort signal into TaskGroup tasks
       - Check abort.isAborted before executing each tool
       - On abort, yield "Tool execution aborted" as tool result

RED:  Write test: abort during batch execution stops remaining batches
      Assert: only first batch executes; subsequent batches skipped

GREEN: Add abort check between batches in planBatches loop

RED:  Write test: abort during streaming stops provider stream
      Assert: stream terminates; partial message preserved

GREEN: Already handled by existing abort check in stream loop
       (verify this works correctly)
```

**Files to modify**:
- `Sources/PiChat/Agent/Agent.swift` (runLoop tool execution + batch loop)
- `Tests/PiChatTests/AgentTests/AgentTests.swift` (new tests)

---

### Phase 3: Tool Output Size Limits (CRITICAL)

**Problem**: No truncation on tool outputs. A `read` of a 10GB file or a `bash`
command with massive stdout will OOM the process.

**TDD Steps**:

```
RED:  Write test: tool returns 2MB output
      Assert: ToolOutput.content is truncated to ~1MB with "... (truncated)" marker

GREEN: Add truncation logic to ToolOutput or Agent tool result handling:
       - const MAX_TOOL_OUTPUT_BYTES = 1_000_000
       - Truncate content exceeding limit
       - Append truncation notice

RED:  Write test: bash tool output > 1GB
      Assert: output capped at 1GB with truncation marker

GREEN: Add BASH_FILE_LIMIT_BYTES constant and enforcement

RED:  Write test: read tool with > 100MB file
      Assert: read returns first 1MB + truncation notice

GREEN: Add READ_TOOL_MAX_BYTES check in ReadTool.execute

RED:  Write test: tool output with 5000+ lines
      Assert: output truncated to 2000 lines

GREEN: Add line-based truncation for text outputs
```

**Files to modify**:
- `Sources/PiChat/Tool/Cache.swift` (truncation on cache set)
- `Sources/PiChat/Agent/Agent.swift` (truncation on tool result append)
- New: `Sources/PiChat/Tool/ToolOutputTruncator.swift`
- `Tests/PiChatTests/ToolTests/CacheTests.swift` (new tests)

---

### Phase 4: Message History Bounds (CRITICAL)

**Problem**: `messages` array grows unbounded. A long session with many tool calls
can consume arbitrary memory.

**TDD Steps**:

```
RED:  Write test: agent with 10,001 messages
      Assert: after adding message, messages.count == 10,000
      Assert: oldest message (after system prompt) is evicted

GREEN: Add MAX_AGENT_MESSAGES = 10_000 constant
       In Agent.runLoop, after appending user message:
       - If messages.count > MAX_AGENT_MESSAGES
       - Remove oldest non-system message(s)

RED:  Write test: system prompt message is never evicted
      Assert: system prompt preserved after eviction

GREEN: Eviction loop skips .system role messages

RED:  Write test: eviction logs a warning
      Assert: warning emitted (test via callback or log capture)

GREEN: Add os_log/tracing call on eviction
```

**Files to modify**:
- `Sources/PiChat/Agent/Agent.swift` (add eviction logic)
- `Tests/PiChatTests/AgentTests/AgentTests.swift` (new tests)

---

### Phase 5: Queue Overflow Observability (HIGH)

**Problem**: Queue drops oldest message silently when capacity exceeded.

**TDD Steps**:

```
RED:  Write test: push 101 messages to steering queue (capacity=100)
      Assert: queue.count == 100
      Assert: oldest message was dropped

GREEN: Already works — verify behavior

RED:  Write test: queue overflow emits log/warning
      Assert: warning callback fired or log entry created

GREEN: Add logging in MessageQueue.pushSteering/pushFollowUp
       when overflow occurs

RED:  Write test: follow-up queue overflow also logs

GREEN: Same pattern for followUp
```

**Files to modify**:
- `Sources/PiChat/Agent/Queue.swift` (add logging)
- `Tests/PiChatTests/AgentTests/QueueTests.swift` (new tests)

---

### Phase 6: Concurrent Tool Parallelism Cap (CRITICAL)

**Problem**: All tools run simultaneously. On a 4-core machine, 50 concurrent tools
will thrash the thread pool and cause contention.

**TDD Steps**:

```
RED:  Write test: agent with 20 tools, maxParallelTools=4
      Assert: at most 4 tools execute concurrently
      (measure via timestamp tracking or concurrency counter)

GREEN: Add maxConcurrentTools property to AgentConfig
       In runLoop, limit TaskGroup concurrency:
       - Use withTaskGroup but process tools in batches of maxConcurrentTools
       - OR use AsyncStream with semaphore pattern

RED:  Write test: default maxConcurrentTools is based on host CPUs
      Assert: value is between 8 and 64

GREEN: Add resolveConcurrentToolLimit() function
       - ProcessInfo.processInfo.activeProcessorCount
       - Clamp to MIN=8, MAX=64

RED:  Write test: explicit override via config

GREEN: Allow AgentConfig.maxConcurrentTools override
```

**Files to modify**:
- `Sources/PiChat/Agent/Agent.swift` (concurrency limiting)
- `Sources/PiChat/Agent/Config.swift` (add maxConcurrentTools)
- `Tests/PiChatTests/AgentTests/AgentTests.swift` (new tests)

---

### Phase 7: Tool Output Artifact Redaction (HIGH)

**Problem**: Large tool outputs consume context window tokens. No mechanism to
compress or redact large outputs before sending to LLM.

**TDD Steps**:

```
RED:  Write test: tool output > 1MB
      Assert: output stored as artifact with metadata
      Assert: message contains summary, not full content

GREEN: Implement ToolOutputArtifact:
       - Store full output in cache
       - Replace message content with summary + artifact reference

RED:  Write test: tool output < 1MB stored normally

GREEN: Threshold check before redaction

RED:  Write test: artifact includes schema version, size, redaction policy

GREEN: Add structured artifact metadata
```

**Files to modify**:
- New: `Sources/PiChat/Tool/ToolOutputArtifact.swift`
- `Sources/PiChat/Agent/Agent.swift` (apply redaction on tool results)
- `Tests/PiChatTests/ToolTests/CacheTests.swift` (new tests)

---

### Phase 8: Tool Approval Gate (HIGH)

**Problem**: No way to require user approval before executing dangerous tools.

**TDD Steps**:

```
RED:  Write test: agent with approval gate on "bash" tool
      Assert: toolExecutionStart emitted, tool waits for approval
      Assert: on approval, tool executes

GREEN: Add ToolApprovalHandler typealias to AgentConfig
       Add ToolApprovalRequest/ToolApprovalDecision types
       In runLoop tool execution:
       - Before executing each tool, check if approval handler is set
       - If set, call handler with ToolApprovalRequest
       - On Deny, return "Tool denied: <reason>" as tool result

RED:  Write test: approval denial prevents tool execution

GREEN: Return Deny result as tool output

RED:  Write test: approval request includes tool name and arguments

GREEN: Populate ToolApprovalRequest from ToolCall
```

**Files to modify**:
- `Sources/PiChat/Agent/Config.swift` (add approval types)
- `Sources/PiChat/Agent/Agent.swift` (approval check in tool execution)
- `Tests/PiChatTests/AgentTests/AgentTests.swift` (new tests)

---

### Phase 9: HTTP Request Timeout (HIGH)

**Problem**: No provider-aware timeouts. Local MLX inference can take minutes
on cold start but uses URLSession's default 60s timeout.

**TDD Steps**:

```
RED:  Write test: local provider URL (127.0.0.1:8080) gets 600s timeout
      Assert: request timeout is 600s

GREEN: Add provider-aware timeout resolution:
       - urlIsLocalProvider(url) -> true for localhost/127.x
       - Remote: 60s default
       - Local: 600s default
       - Override via env PI_HTTP_REQUEST_TIMEOUT_SECS

RED:  Write test: env override PI_HTTP_REQUEST_TIMEOUT_SECS=30
      Assert: timeout is 30s for all providers

GREEN: Read env var in timeout resolution

RED:  Write test: PI_HTTP_REQUEST_TIMEOUT_SECS=0 disables timeout

GREEN: Handle 0 as "no timeout"
```

**Files to modify**:
- `Sources/PiChat/Provider/SSESession.swift` (timeout configuration)
- New: `Sources/PiChat/Provider/HTTPRequestConfig.swift`
- Integration tests

---

### Phase 10: Rich Error Taxonomy (HIGH)

**Problem**: Generic errors make debugging hard. No actionable diagnostics.

**TDD Steps**:

```
RED:  Write test: provider error includes provider name and message
      Assert: error description contains both

GREEN: Expand PiChatError enum:
       - .provider(name: String, message: String)
       - .tool(name: String, message: String)
       - .auth(message: String, code: AuthDiagnosticCode)
       - .config(message: String)
       - .session(message: String)

RED:  Write test: auth error includes remediation hint

GREEN: Add remediation() method to AuthDiagnosticCode

RED:  Write test: tool error includes tool name for context

GREEN: Wrap tool errors with tool name context
```

**Files to modify**:
- New: `Sources/PiChat/Core/PiChatError.swift`
- All provider/tool files (replace generic errors)
- `Sources/PiChat/Agent/Agent.swift` (error wrapping)

---

### Phase 11: Stream Partial Recovery (MEDIUM)

**Problem**: If stream ends without `.done` event, partial content is lost.

**TDD Steps**:

```
RED:  Write test: stream ends without .done
      Assert: partial assistant message preserved in history
      Assert: error state set on message

GREEN: In runLoop stream processing:
       - After stream ends, if no .done received:
       - Check if assistantMessage has content
       - If yes, preserve it with error state
       - If no, throw error as before

RED:  Write test: partial message includes all received text

GREEN: Track whether .done was received; handle fallback
```

**Files to modify**:
- `Sources/PiChat/Agent/Agent.swift` (stream completion handling)
- `Tests/PiChatTests/AgentTests/AgentTests.swift` (new tests)

---

### Phase 12: Context Building Optimization (MEDIUM)

**Problem**: `requestMessages` cloned every turn even when no mutation needed.

**TDD Steps**:

```
RED:  Write test: verify message history not mutated during request
      (This is implicitly tested by existing tests)

GREEN: Optimize buildRequestMessages:
       - Only clone when system prompt needs injection
       - Use lazy/deferred system prompt insertion

RED:  Write test: system prompt only injected once per request

GREEN: Verify existing logic is correct (already checks
       !requestMessages.contains(where: { $0.role == .system }))
```

**Files to modify**:
- `Sources/PiChat/Agent/Agent.swift` (runLoop request building)

---

### Phase 13: Session Compaction (COMPLETED)

**Problem**: Long sessions exceed context window with no compaction.

**Implementation**: `SessionCompactor` with opt-in `compactionEnabled` flag. Estimates tokens (~4 chars/token), summarizes oldest messages while preserving system prompt + 6 most recent messages. Committed in `d744efc`.

---

### Phase 14: VCR Recording (HIGH)

**Problem**: Integration tests hit real APIs. No deterministic replay. Flaky tests when network is slow or services down.

**TDD Steps**:

```
RED:  Write test: URLSession records request/response to cassette
      Assert: HTTP request JSON written to disk

GREEN: Implement VCRRecorder:
       - Intercept URLSession data tasks
       - Record request metadata + response body + status
       - Write to .vcr cassette file (JSON)

RED:  Write test: playback mode replays recorded response
      Assert: no network call made; response from cassette

GREEN: Implement VCRPlayer:
       - Match incoming request to recorded cassette
       - Return recorded response
       - Support fuzzy matching (URL, method, body hash)

RED:  Write test: missing cassette falls through to network
      Assert: network call proceeds normally

GREEN: VCR mode enum: .record, .playback, .passthrough (none)
```

**Files to modify**:
- New: `Sources/PiChat/Test/VCRRecorder.swift`
- New: `Sources/PiChat/Test/VCRPlayer.swift`
- `Sources/PiChat/Provider/SSESession.swift` (inject VCR intercept)
- `Tests/PiChatTests/ToolTests/VCRTests.swift` (new tests)

---

### Phase 15: Semantic Context Bundle (HIGH)

**Problem**: Agent has no workspace awareness. It can't see project structure, relevant files, or recent changes.

**TDD Steps**:

```
RED:  Write test: build context from workspace directory
      Assert: list of relevant files included in system prompt

GREEN: Implement WorkspaceContextBuilder:
       - Walk project directory (respect .gitignore)
       - Identify key files (README, Package.swift, etc.)
       - Generate summary string

RED:  Write test: context respects token budget
      Assert: truncated to N tokens if too large

GREEN: Add token-aware truncation to context builder

RED:  Write test: git diff injects recent changes
      Assert: recent commit messages / changed files in context

GREEN: Integrate with git status for active changes
```

**Files to modify**:
- New: `Sources/PiChat/Context/WorkspaceContextBuilder.swift`
- `Sources/PiChat/Agent/Agent.swift` (inject context into system prompt)
- `Tests/PiChatTests/ContextTests/WorkspaceContextTests.swift` (new tests)

---

### Phase 16: Tool Execution Events (MEDIUM)

**Problem**: Only `toolExecutionStart`/`toolExecutionEnd` events. No streaming tool progress in UI.

**TDD Steps**:

```
RED:  Write test: long-running tool yields progress events
      Assert: .toolProgress(name, partialOutput) emitted during execution

GREEN: Add ToolExecutionEvent enum:
       - .started(toolName)
       - .progress(toolName, outputSoFar)
       - .completed(toolName, result)
       - .failed(toolName, error)

RED:  Write test: ShellTool streams stdout as progress events
      Assert: line-by-line progress for bash commands

GREEN: Modify ShellTool to yield progress via continuation
```

**Files to modify**:
- `Sources/PiChat/Agent/Event.swift` (add progress event)
- `Sources/PiChat/Core/Agent/Tools/ShellTool.swift` (stream stdout)
- `Sources/PiChat/UI/AgentTimelineViews.swift` (render progress)
- `Tests/PiChatTests/AgentTests/AgentTests.swift` (new tests)

---

## Verification Checklist

After each phase, run:

```bash
# Compile
swift build

# Lint
swiftlint --strict

# Format
swiftformat --lint Sources

# Unit tests
swift test --filter PiChatTests

# Integration tests (if live server available)
swift test --filter PiChatIntegrationTests
```

## Commit Convention

After each phase passes all gates:

```
phase N: <summary of what changed>

- What was broken/missing
- What the fix adds
- Test coverage added
```

## Priority Order

### Completed
1. ✅ **Phase 1** (Tool Effects Scheduling) — correctness fix, prevents data races
2. ✅ **Phase 2** (Tool Abort Awareness) — cancellation support
3. ✅ **Phase 3** (Tool Output Size Limits) — OOM prevention
4. ✅ **Phase 4** (Message History Bounds) — OOM prevention
5. ✅ **Phase 5** (Queue Overflow Observability) — observability
6. ✅ **Phase 6** (Concurrent Tool Parallelism Cap) — resource protection
7. ✅ **Phase 7** (Tool Output Artifact Redaction) — context management
8. ✅ **Phase 8** (Tool Approval Gate) — safety
9. ✅ **Phase 9** (HTTP Request Timeout) — reliability
10. ✅ **Phase 10** (Rich Error Taxonomy) — DX
11. ✅ **Phase 11** (Stream Partial Recovery) — UX
12. ✅ **Phase 12** (Context Building Optimization) — performance
13. ✅ **Phase 13** (Session Compaction) — context window management

### Remaining
14. **Phase 14** (VCR Recording) — test determinism
15. **Phase 15** (Semantic Context Bundle) — workspace awareness
16. **Phase 16** (Tool Execution Events) — streaming tool progress

### Dropped
- ~~Model registry + cost tracking~~ — Use provider dashboards directly; too maintenance-heavy

## What PiChat Already Does Well

- **Duplicate tool call detection** — PiChat detects repeated identical tool call signatures and stops. pi_agent_rust does not have this.
- **Soft handoff** — Both implement the same 80% threshold warning. PiChat's implementation is clean.
- **Concurrent run guard** — Both prevent re-entrant agent runs.
- **Sub-agent delegation** — PiChat has `SubAgentTool` with `SubAgentConcurrencyLimiter`. pi_agent_rust handles this via extensions.
- **MCP tool filtering** — PiChat does lexical per-turn filtering of MCP tools. pi_agent_rust doesn't have this.
- **Thinking content normalization** — PiChat has sophisticated `ThinkingContentExtractor` and inverted channel handling. pi_agent_rust handles thinking natively.
- **Test coverage** — PiChat has 46 test files covering agent, tools, providers, sessions, and integration scenarios.
