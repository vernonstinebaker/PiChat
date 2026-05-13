# PiChat v2 — TDD Implementation Plan

> **Goal:** A modular, testable, Swift-native agent application that combines PiChat's clean SwiftUI architecture with `pi_agent_rust`'s deeper agent/event capabilities — ending up strictly **better** than `pi_agent_rust` in code quality, test coverage, modularity, and runtime correctness.

---

## Core Design Principles

1. **True modularity.** Every subsystem has its own module boundary. No 10K-line files. Each module declares a public API surface and hides internals.
2. **TDD from day one.** Every phase starts with an empty test file and a failing test. No feature is "done" until its test suite passes.
3. **Swift-native concurrency.** Actors for mutable state. `AsyncSequence` for streams. Structured task groups for scoped parallelism. No raw locks or manual thread management.
4. **Type-safe state.** Enums with associated values. `Codable` for persistence. Make illegal states unrepresentable. `pi_agent_rust` leans on `String`-ly typed enums and free-form JSON — we use strong types.
5. **Protocol-based seams.** Every dependency is an abstract protocol at the module boundary, injectable in tests and swappable at runtime.
6. **Composability over configuration.** A small, well-chosen set of composable abstractions beats a large config struct with 40 optional fields.
7. **Event system with backpressure.** Structured stream events (not opaque callbacks). Async sequences consumers can throttle, filter, and transform.
8. **Simplicity where it counts.** Session persistence does not need a V2 sidecar with cold-start tracing. A single table, two queries, done.

---

## Architecture Overview

```
PiChat/
├── Core/                  # Foundation types, errors, protocols
├── Provider/              # LLM provider abstraction + backends
│   ├── Protocol.swift
│   ├── OpenAI.swift
│   ├── Anthropic.swift
│   └── MLX.swift
├── Agent/                 # Orchestration loop, event system, queues
│   ├── Agent.swift
│   ├── Event.swift
│   ├── Queue.swift
│   └── Abort.swift
├── Tool/                  # Tool protocol, registry, scheduling, implementations
│   ├── Protocol.swift
│   ├── Registry.swift
│   ├── Scheduler.swift
│   ├── ReadTool.swift
│   ├── WriteTool.swift
│   ├── EditTool.swift
│   ├── BashTool.swift
│   └── ...
├── Session/               # Persistence, indexing, branching
│   ├── Protocol.swift
│   ├── JSONLStore.swift
│   ├── SQLiteStore.swift
│   ├── Index.swift
│   └── Branch.swift
├── Extension/             # Extension protocol and runtime
│   ├── Protocol.swift
│   ├── Manager.swift
│   └── Events.swift
├── UI/                    # SwiftUI views, view models, settings
│   ├── ChatViewModel.swift
│   ├── AgentViewModel.swift
│   ├── ContentView.swift
│   ├── SettingsView.swift
│   └── ...
└── PiChatApp.swift
```

**Module dependency graph (strict — no cycles):**

```
UI → AgentViewModel → Agent → Tool (read), Session (write), Provider (read)
                           ↘ Provider (write via Agent loop)
                           → Extension (event hooks)

Core is imported by everything.
```

---

## Phase 0: Foundation & Core Types

**Goal:** Define every value type, error type, and protocol that the rest of the system depends on. All types are `Sendable`, `Codable` where applicable, and tested for round-trip serialization.

### Types

```swift
// MARK: - Content

public enum ContentBlock: Codable, Sendable, Equatable {
    case text(TextContent)
    case thinking(ThinkingContent)
    case toolCall(ToolCallBlock)
    case image(ImageContent)
}

public struct TextContent: Codable, Sendable, Equatable {
    public var text: String
}

public struct ThinkingContent: Codable, Sendable, Equatable {
    public var thinking: String
    public var signature: String?
}

public struct ToolCallBlock: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var arguments: [String: JSONValue]
}

public struct ImageContent: Codable, Sendable, Equatable {
    public var data: String  // base64
    public var mimeType: String
}

// MARK: - Message

public enum MessageRole: String, Codable, Sendable {
    case system
    case user
    case assistant
    case tool
}

public struct Message: Codable, Sendable, Identifiable {
    public var id: UUID
    public var role: MessageRole
    public var content: [ContentBlock]
    public var toolCallID: String?
    public var toolName: String?
    public var createdAt: Date
}

// MARK: - Stream Events

public enum StreamEvent: Sendable {
    case start
    case textDelta(String)
    case thinkingDelta(String)
    case thinkingEnd
    case toolCallStart(index: Int, id: String, name: String)
    case toolCallDelta(index: Int, delta: String)
    case toolCallEnd(index: Int)
    case usage(ChatUsage)
    case done(finishReason: FinishReason)
    case error(Error)
}

public enum FinishReason: String, Codable, Sendable {
    case stop
    case length
    case toolCalls = "tool_calls"
    case contentFilter = "content_filter"
    case error
    case aborted
}

// MARK: - Usage

public struct ChatUsage: Codable, Sendable, Equatable {
    public var promptTokens: Int
    public var completionTokens: Int
    public var totalTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int
}

// MARK: - Tool Definition

public struct ToolDefinition: Codable, Sendable, Equatable {
    public var name: String
    public var description: String
    public var inputSchema: [String: JSONValue]
}

// MARK: - Tool Call (wire format)

public struct ToolCall: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var argumentsJSON: String
}

// MARK: - Tool Effects

public struct ToolEffects: OptionSet, Sendable {
    public var rawValue: UInt8
    public static let read = ToolEffects(rawValue: 1 << 0)
    public static let write = ToolEffects(rawValue: 1 << 1)
    public static let network = ToolEffects(rawValue: 1 << 2)
    public static let process = ToolEffects(rawValue: 1 << 3)
}

// MARK: - Provider Errors

public enum ProviderError: Error, Sendable {
    case invalidURL
    case noConnection
    case httpError(statusCode: Int, message: String)
    case encodingError(Error)
    case decodingError(Error)
    case apiError(String)
}
```

### TDD

```swift
// Tests/CoreTests/ContentBlockTests.swift
func test_textContent_roundTrip() throws
func test_thinkingContent_roundTrip() throws
func test_toolCallBlock_roundTrip() throws
func test_imageContent_roundTrip() throws

// Tests/CoreTests/MessageTests.swift
func test_message_codable_allRoles() throws
func test_message_codable_withToolCall() throws
func test_message_codable_withReasoning() throws

// Tests/CoreTests/StreamEventTests.swift
func test_streamEvent_description_allCases() throws

// Tests/CoreTests/ToolEffectsTests.swift
func test_effects_union()
func test_effects_compatible()
func test_effects_parallelSafe()
```

---

## Phase 1: Provider Layer

**Goal:** A clean provider abstraction with working OpenAI and MLX backends. Structured streaming with `StreamEvent`. Full test coverage with VCR-style fixtures.

### Module: `Provider/Protocol.swift`

```swift
public protocol Provider: Sendable {
    var name: String { get }
    var api: String { get }
    var modelID: String { get }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error>
}

public struct StreamOptions: Sendable {
    public var temperature: Double?
    public var maxTokens: Int?
    public var includeReasoning: Bool
    public var toolChoice: ToolChoice?
    public var headers: [String: String]
}

public enum ToolChoice: String, Codable, Sendable {
    case auto
    case required
    case none
}
```

### Module: `Provider/OpenAI.swift`

Key differences from existing PiChat `OpenAICompatibleProvider`:
- Yield `StreamEvent` instead of `ChatStreamChunk` — structured, typed events
- Proper tool call delta accumulation (sparse indices, argument JSON fragments)
- Reasoning (`reasoning_content`) → `StreamEvent.thinkingDelta`
- Usage in final chunk → `StreamEvent.usage`
- `finish_reason: "tool_calls"` → properly assembled tool calls before done event
- Error handling: parse error body, emit `StreamEvent.error`
- SSE parser as a reusable `AsyncSequence` (extract from provider)

### Module: `Provider/Anthropic.swift`

Implement Anthropic Messages API with:
- Streaming via `content_block_start`, `content_block_delta`, `content_block_stop`, `message_stop`
- Extended thinking via `thinking_delta` and `signature_delta`
- Tool use via `tool_use` content blocks
- Map Anthropic events → our `StreamEvent`

### Module: `Provider/MLX.swift`

Keep existing MLX integration but make it conform to the new `Provider` protocol.

### TDD

```swift
// Tests/ProviderTests/OpenAIProviderTests.swift
func test_stream_emitsTextDelta() async throws
func test_stream_accumulatesToolCallDeltas() async throws
func test_stream_handlesSparseToolCallIndex() async throws
func test_stream_emitsThinkingDelta() async throws
func test_stream_emitsUsage() async throws
func test_stream_emitsDoneOnStop() async throws
func test_stream_emitsErrorOnHTTPError() async throws
func test_stream_respectsCancellation() async throws
func test_stream_convertsMessagesCorrectly() async throws
    - system prompt as system role
    - user text → user content
    - assistant text + tool_calls → assistant message
    - tool result → tool role with tool_call_id

// Tests/ProviderTests/AnthropicProviderTests.swift
func test_stream_emitsTextDelta() async throws
func test_stream_emitsThinkingDelta() async throws
func test_stream_emitsToolUse() async throws
func test_stream_convertsMessages() async throws

// Tests/ProviderTests/ProviderFactoryTests.swift
func test_factory_returnsCorrectProviderForModel()
func test_factory_throwsForUnknownModel()
```

---

## Phase 2: Agent Loop

**Goal:** A correct, testable agent orchestration loop with abort support, steering/follow-up queues, iteration budget management, and structured event output.

### Module: `Agent/Agent.swift`

This is the core orchestrator. It is an **actor** (not a class with manual locking).

```swift
public actor Agent {
    private var provider: any Provider
    private var tools: ToolRegistry
    private var messages: [Message]
    private var config: AgentConfig
    private var queue: MessageQueue

    public func run(
        input: String,
        abort: AbortSignal? = nil
    ) -> AsyncThrowingStream<AgentEvent, Error>

    public func run(
        messages: [Message],
        abort: AbortSignal? = nil
    ) -> AsyncThrowingStream<AgentEvent, Error>

    public func queueSteering(_ message: Message)
    public func queueFollowUp(_ message: Message)
}
```

The `run` method:
1. Appends user message to history
2. Loops:
   a. Drains steering queue
   b. Builds provider context (system prompt + history + tool defs)
   c. Streams completion from provider
   d. If tool calls: executes tools (via `ToolRegistry`), appends results, repeats
   e. If no tool calls: emits final assistant message, checks follow-up queue
3. Returns final assistant message

### Module: `Agent/Event.swift`

```swift
public enum AgentEvent: Sendable {
    case agentStart
    case agentEnd(Result<Message, Error>)
    case turnStart(index: Int)
    case turnEnd(index: Int, latency: TurnLatency?)
    case messageStart(Message)
    case messageUpdate(Message, streamEvent: StreamEvent)
    case messageEnd(Message)
    case toolExecutionStart(toolCallID: String, name: String, args: [String: JSONValue])
    case toolExecutionEnd(toolCallID: String, name: String, result: Result<ToolOutput, Error>)
    case error(String)
}

public struct TurnLatency: Sendable {
    public var totalMS: Int64
    public var providerStreamingMS: Int64
    public var toolExecutionMS: Int64
    public var persistenceMS: Int64
}
```

### Module: `Agent/Queue.swift`

```swift
public struct MessageQueue: Sendable {
    public var steeringMode: DeliveryMode
    public var followUpMode: DeliveryMode

    public enum DeliveryMode: String, Sendable {
        case all
        case oneAtATime
    }

    public mutating func pushSteering(_ message: Message)
    public mutating func pushFollowUp(_ message: Message)
    public mutating func popSteering() -> [Message]
    public mutating func popFollowUp() -> [Message]
}
```

### Module: `Agent/Abort.swift`

```swift
public struct AbortSignal: Sendable {
    public func abort()
    public var isAborted: Bool { get }
    public func wait() async
}
```

### TDD

```swift
// Tests/AgentTests/AgentTests.swift
func test_run_appendsUserMessage() async throws
func test_run_emitsAgentStartAndEnd() async throws
func test_run_streamsAssistantResponse() async throws
func test_run_executesToolCallAndLoops() async throws
func test_run_stopsAtMaxIterations() async throws
func test_run_abortStopsMidStream() async throws
func test_run_abortMidTool() async throws
func test_run_steeringQueueDeliveredBeforeTurn() async throws
func test_run_followUpQueueDeliveredAtIdle() async throws
func test_run_propagatesProviderError() async throws
func test_run_toolErrorContinuesLoop() async throws
func test_run_emptyResponseHandling() async throws
func test_run_respectsCancellation() async throws

// Tests/AgentTests/QueueTests.swift
func test_pushPopSteering() async
func test_pushPopFollowUp() async
func test_modeAllReturnsAll() async
func test_modeOneAtATimeReturnsOne() async
func test_maxSizeEnforced() async

// Tests/AgentTests/AbortTests.swift
func test_abortSetsFlag() async
func test_abortNotifiesWaiters() async
func test_abortMultipleWaitersAllWake() async
```

---

## Phase 3: Tool System

**Goal:** A tool abstraction with schema, effects declarations, concurrent scheduling, output caching, and streaming updates — built for testability from the start.

### Module: `Tool/Protocol.swift`

```swift
public protocol Tool: Sendable {
    var definition: ToolDefinition { get }
    var effects: ToolEffects { get }
    func execute(
        _ call: ToolCall,
        onUpdate: (@Sendable (ToolUpdate) -> Void)?
    ) async throws -> ToolOutput
}

public struct ToolOutput: Sendable {
    public var content: [ContentBlock]
    public var isError: Bool
}

public struct ToolUpdate: Sendable {
    public var content: String  // incremental output
}
```

### Module: `Tool/Registry.swift`

```swift
public actor ToolRegistry {
    public func register(_ tool: any Tool)
    public func definitions() -> [ToolDefinition]
    public func execute(
        _ call: ToolCall,
        onUpdate: (@Sendable (ToolUpdate) -> Void)?
    ) async throws -> ToolOutput

    /// Execute compatible tool calls in parallel batches.
    public func executeAll(
        _ calls: [ToolCall],
        onUpdate: (@Sendable (ToolUpdate) -> Void)?
    ) async throws -> [ToolOutput]
}
```

Key innovation over pi_agent_rust: `executeAll` uses the `ToolEffects` declarations to **batch compatible calls** for parallel execution. Read-only tools (read, grep, find) run concurrently. Write tools and process tools are serialized.

### Module: `Tool/Scheduler.swift`

```swift
public struct ToolScheduler {
    /// Plan execution batches from a set of tool calls.
    /// Groups compatible calls into concurrent batches.
    public func planBatches(_ calls: [ToolCall], tools: ToolRegistry) -> [[ToolCall]]
}
```

### Module: `Tool/Cache.swift`

Output caching based on tool input + dependency fingerprinting:

```swift
public actor ToolOutputCache {
    public func get(key: String, deps: [CacheDependency]) -> ToolOutput?
    public func set(key: String, deps: [CacheDependency], output: ToolOutput)
}
```

### Built-in tools

| Tool | Effects | Description |
|------|---------|-------------|
| `ReadTool` | read | Read files with line numbers, image support |
| `WriteTool` | write | Create/overwrite files |
| `EditTool` | write | String replacement editing |
| `BashTool` | process | Shell command execution with timeout |
| `GrepTool` | read | Content search with context |
| `FindTool` | read | File discovery with glob |
| `LsTool` | read | Directory listing |
| `HashlineEditTool` | write | Precise edits using LINE#HASH |

### TDD

```swift
// Tests/ToolTests/ToolRegistryTests.swift
func test_registerAndLookup() async
func test_executeReturnsOutput() async throws
func test_executeUnknownToolThrows() async throws
func test_definitionsReturnsAll() async

// Tests/ToolTests/SchedulerTests.swift
func test_readToolsRunConcurrently() async
func test_writeToolsAreSerialized() async
func test_mixedEffectsBatch() async
func test_singleCallBatch() async

// Tests/ToolTests/CacheTests.swift
func test_cacheHit() async
func test_cacheMiss() async
func test_cacheInvalidationOnDependencyChange() async
func test_cacheMaxSize() async

// Tests/ToolTests/ReadToolTests.swift
func test_readsFile() async throws
func test_readsFileWithLineNumbers() async throws
func test_truncatesLongOutput() async throws
func test_outsideCwdRejected() async throws
func test_imageFile() async throws

// Tests/ToolTests/BashToolTests.swift
func test_executeCommand() async throws
func test_timeoutKillsProcess() async throws
func test_outputTruncation() async throws
func test_outsideCwdRejected() async throws

// Tests/ToolTests/WriteToolTests.swift
func test_writesFile() async throws
func test_outsideCwdRejected() async throws

// Tests/ToolTests/EditToolTests.swift
func test_editExistingFile() async throws
func test_editNonExistentFileFails() async throws

// Tests/ToolTests/GrepToolTests.swift
func test_grepFindsMatches() async throws
func test_grepWithContext() async throws
func test_grepRespectsLimit() async throws

// Tests/ToolTests/FindToolTests.swift
func test_findByGlob() async throws
func test_findByPattern() async throws
func test_findRespectsLimit() async throws
```

---

## Phase 4: Session System

**Goal:** Session persistence that is correct, reliable, and simple — not over-engineered. JSONL storage. No V2 sidecar. No cold-start tracing. Simple branching via linked-list entries.

### Module: `Session/Protocol.swift`

```swift
public protocol SessionStore: Sendable {
    func read(id: UUID) async throws -> SessionData?
    func write(_ data: SessionData) async throws
    func delete(id: UUID) async throws
    func listSessions() async throws -> [SessionMetadata]
    func close() async throws
}

public struct SessionData: Codable, Sendable {
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var messages: [Message]
    public var config: SessionConfig
}

public struct SessionConfig: Codable, Sendable {
    public var model: String
    public var provider: String
    public var temperature: Double
    public var maxTokens: Int
    public var includeReasoning: Bool
}

public struct SessionMetadata: Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var messageCount: Int
    public var createdAt: Date
    public var updatedAt: Date
}
```

### Module: `Session/JSONLStore.swift`

JSONL-based storage:
- One file per session
- Header line (version + metadata) + data lines (each a JSON entry)
- Entries: `message`, `modelChange`, `compaction`
- Append-only until compaction
- File-level lock for concurrent access safety

### Module: `Session/SQLiteStore.swift` (optional, Feature flag)

SQLite-based storage:
- `sessions` table: `id TEXT, title TEXT, created_at INTEGER, updated_at INTEGER, messages_blob BLOB, config TEXT`
- Single query for listing, single query for loading
- WAL mode for concurrent reads

### Module: `Session/Index.swift`

Simple in-memory session index for quick listing:
- Scans session directory on startup
- Caches metadata in a JSON file (`.pi/sessions/index.json`)
- Incremental refresh by comparing file modification times

### Module: `Session/Branch.swift`

Simple branching via parent pointers:

```swift
public struct BranchEntry: Codable, Sendable {
    public var id: UUID
    public var parentID: UUID?
    public var message: Message
}
```

No complex tree data structure. A branch is just an entry with a `parentID`. The current path is resolved by following parent pointers from the leaf.

### TDD

```swift
// Tests/SessionTests/JSONLStoreTests.swift
func test_writeAndRead() async throws
func test_writeAndList() async throws
func test_delete() async throws
func test_overwriteExisting() async throws
func test_concurrentWrites() async throws
func test_corruptedFileReturnsNil() async throws
func test_compaction() async throws
func test_multipleEntriesRoundTrip() async throws

// Tests/SessionTests/IndexTests.swift
func test_scansDirectory() async throws
func test_incrementalRefresh() async throws
func test_detectsNewSessions() async throws
func test_detectsDeletedSessions() async throws

// Tests/SessionTests/BranchTests.swift
func test_linearChain() async throws
func test_forkWithParentID() async throws
func test_resolveCurrentPath() async throws
```

---

## Phase 5: Extension System

**Goal:** An extension system that allows third-party tools and event hooks — but kept simpler than pi_agent_rust's QuickJS-heavy approach.

### Module: `Extension/Protocol.swift`

```swift
public protocol Extension: Sendable {
    var id: String { get }
    var name: String { get }

    /// Tools this extension provides.
    var tools: [any Tool] { get }

    /// Handle a lifecycle event.
    func handleEvent(_ event: ExtensionEvent) async throws -> ExtensionResponse?
}

public enum ExtensionEvent: Sendable {
    case agentStart(sessionID: String)
    case agentEnd
    case turnStart
    case turnEnd
    case context([Message])
    case beforeToolCall(toolCall: ToolCall)
    case afterToolCall(toolCall: ToolCall, result: ToolOutput)
}

public enum ExtensionResponse: Sendable {
    case modifiedMessages([Message])
    case modifiedResult(ToolOutput)
    case none
}
```

### Module: `Extension/Manager.swift`

```swift
public actor ExtensionManager {
    public func register(_ ext: any Extension)
    public func tools() -> [any Tool]
    public func dispatchEvent(_ event: ExtensionEvent) async throws
    public func dispatchEventWithResponse(_ event: ExtensionEvent) async throws -> ExtensionResponse?
}
```

### TDD

```swift
// Tests/ExtensionTests/ManagerTests.swift
func test_registerExtensionProvidesTools() async
func test_eventDispatchedToAll() async
func test_contextEventReturnsModifiedMessages() async throws
func test_beforeToolCallEventReturnsModifiedResult() async throws
func test_extensionErrorFailOpen() async
func test_extensionEventTimeout() async throws
```

---

## Phase 6: UI Integration

**Goal:** Rewrite the SwiftUI layer on top of the new `Agent` actor and `SessionStore`. Keep PiChat's clean appearance but add power features: conversation history, model switching, reasoning visibility, session management.

### Key ViewModel

```swift
@MainActor @Observable
public final class AgentViewModel {
    public private(set) var messages: [Message] = []
    public private(set) var isStreaming = false
    public private(set) var currentReasoning = ""
    public private(set) var currentResponse = ""
    public private(set) var currentToolCalls: [ToolCall] = []
    public private(set) var lastError: String?

    private let agent: Agent
    private let session: SessionStore?

    public func send(_ text: String) async
    public func stop()
    public func clear()
    public func compact()
    public func retry()
}
```

### TDD

```swift
// Tests/UITests/AgentViewModelTests.swift
func test_sendAppendsUserMessage() async
func test_sendStreamsAssistantResponse() async
func test_sendStreamsReasoning() async
func test_stopCancelsInFlight() async
func test_clearResetsState() async
func test_retryRepeatsLastPrompt() async
func test_errorStateDisplays() async

// Tests/UITests/SessionViewModelTests.swift
func test_loadListOfSessions() async
func test_createNewSession() async
func test_deleteSession() async
func test_switchSession() async
```

---

## Phase 7: Performance & Polish

**Goal:** Production readiness — cold-start optimization, memory management, latency tracking.

### Features

1. **Session cold-start optimization**
   - Lazy-load session messages (load header first, tail-load recent N messages)
   - Background indexing refresh

2. **Memory pressure management**
   - Progressive collapse of tool output under memory pressure
   - Remove thinking content from old messages at pressure threshold
   - Conversation truncation at critical level (with session file fallback)

3. **Latency tracking**
   - Per-turn breakdown: provider streaming, tool execution, persistence
   - P50/P95/P99/P99.9 latency percentiles

4. **Tool output cache**
   - In-memory LRU cache with dependency fingerprinting
   - Auto-invalidation on file modification

5. **Provider fallback**
   - If primary provider fails with an retriable error, try next configured provider

### TDD

```swift
// Tests/PerformanceTests/LatencyTrackingTests.swift
func test_turnBreakdownAccumulates() async
func test_percentileCalculation() async

// Tests/PerformanceTests/MemoryPressureTests.swift
func test_progressiveCollapse() async
func test_thinkingRemovalAtPressure() async
func test_conversationTruncationAtCritical() async
```

---

## Implementation Order & Dependencies

```
Phase 0: Core Types (no dependencies)                    [1-2 days]
    ↓
Phase 1: Provider Layer (depends on Phase 0)              [3-5 days]
    ↓
Phase 3: Tool System (depends on Phase 0)                  [3-5 days]
    ↓ (Phase 2 and 3 can be partially parallelized)
Phase 2: Agent Loop (depends on Phase 0, 1, 3)            [4-6 days]
    ↓
Phase 4: Session System (depends on Phase 0, 2)           [3-5 days]
    ↓
Phase 5: Extension System (depends on Phase 0, 2, 3)      [2-4 days]
    ↓
Phase 6: UI Integration (depends on Phase 0-5)            [3-5 days]
    ↓
Phase 7: Performance & Polish (depends on Phase 0-6)      [2-4 days]
```

**Total estimate:** 21-36 days of focused implementation.

---

## Key Design Decisions vs pi_agent_rust

| Area | pi_agent_rust | PiChat v2 (this plan) | Why |
|------|---------------|----------------------|-----|
| Concurrency | Custom runtime (asupersync) + `Arc<Mutex>` | Swift actors + async/await | Native, simpler, compiler-enforced safety |
| Provider types | Large enum (Api/KnownProvider) + compat configs | Protocol with concrete implementations | Testable, swappable, no giant match statements |
| Stream events | Callback-based (`on_event` closure) | `AsyncThrowingStream<AgentEvent>` | Backpressure, filtering, composition |
| Tool scheduling | Manual effect-based batching in agent loop | `ToolScheduler.planBatches()` | Tested independently, replacable strategy |
| Session storage | JSONL + SQLite + V2 sidecar + cold-start tracing | JSONL (primary) + optional SQLite | Simpler, fewer bugs, still correct |
| Session branching | Full tree with branch picker UI | Parent-pointer linked list | Simpler, enough for fork/continue use cases |
| Extensions | QuickJS runtime + capability policy + conformance harness | Protocol-based Swift extensions | Native Swift, no JS engine maintenance burden |
| Error handling | `thiserror` + stringly-typed | `Codable` error types + `Result` | Type safety, pattern matching |
| Testing | Unit tests + fixture-based conformance tests | XCTest with TDD throughout | Same quality, cleaner Swift patterns |
| UI | Terminal TUI (bubbletea/charmed_rust) | SwiftUI (native macOS/iOS) | Better UX, less code for native features |

---

## How This Plan Is "Better" Than pi_agent_rust

1. **Every module is independently testable.** pi_agent_rust has large files with mixed concerns. This plan has small, focused modules with protocol-based seams.

2. **The agent loop is an actor, not a mutex-protected struct.** Swift actors give data-race safety at compile time. pi_agent_rust uses `Arc<Mutex>` everywhere and crosses `.await` points with locks held — a known correctness hazard.

3. **Stream events are an `AsyncSequence`, not a callback closure.** Consumers can throttle, buffer, combine, or filter the event stream without the producer knowing or caring. pi_agent_rust's `on_event: impl Fn(AgentEvent)` couples producer to consumer.

4. **Tool scheduling is a pure function.** `ToolScheduler.planBatches()` takes calls + tool effects, returns batches. Pure, testable, no I/O. pi_agent_rust's scheduling is embedded in the agent loop as inline logic.

5. **Session persistence is simple and correct.** One file per session. Append-only JSONL with optional compaction. No V2 sidecar, no cold-start tracing, no SQLite→JSONL migration paths. pi_agent_rust's session module has accumulated too many storage backends and migration strategies.

6. **The extension system is Swift-native.** No QuickJS dependency, no JS engine crash surface, no capability policy complexity. Extensions are protocol implementations. pi_agent_rust's QuickJS runtime adds ~20K lines of complexity for a feature that could be simpler.

7. **TDD is built into the plan, not retrofitted.** Each phase starts with the test file. pi_agent_rust has tests, but they were written alongside or after the code — the plan here inverts that.

---

## Phase-by-Phase Test Verification

Each phase ends with a verification step:

```
Phase 0: swift test --filter CoreTests → all green
Phase 1: swift test --filter ProviderTests → all green
Phase 2: swift test --filter AgentTests → all green
Phase 3: swift test --filter ToolTests → all green
Phase 4: swift test --filter SessionTests → all green
Phase 5: swift test --filter ExtensionTests → all green
Phase 6: swift test --filter UITests → all green
Phase 7: swift test --filter PerformanceTests → all green
```

Final gate: `swift test` → 100% pass, zero warnings.

---

## Files to Create

```
PiChat/
├── Sources/
│   ├── Core/
│   │   ├── ContentBlock.swift
│   │   ├── Message.swift
│   │   ├── StreamEvent.swift
│   │   ├── ToolTypes.swift
│   │   └── Errors.swift
│   ├── Provider/
│   │   ├── Protocol.swift
│   │   ├── StreamOptions.swift
│   │   ├── OpenAI.swift
│   │   ├── SSESession.swift
│   │   ├── Anthropic.swift
│   │   └── MLX.swift
│   ├── Agent/
│   │   ├── Agent.swift
│   │   ├── Event.swift
│   │   ├── Queue.swift
│   │   ├── Abort.swift
│   │   └── Config.swift
│   ├── Tool/
│   │   ├── Protocol.swift
│   │   ├── Registry.swift
│   │   ├── Scheduler.swift
│   │   ├── Cache.swift
│   │   ├── ReadTool.swift
│   │   ├── WriteTool.swift
│   │   ├── EditTool.swift
│   │   ├── BashTool.swift
│   │   ├── GrepTool.swift
│   │   ├── FindTool.swift
│   │   └── LsTool.swift
│   ├── Session/
│   │   ├── Protocol.swift
│   │   ├── JSONLStore.swift
│   │   ├── SQLiteStore.swift
│   │   ├── Index.swift
│   │   └── Branch.swift
│   ├── Extension/
│   │   ├── Protocol.swift
│   │   └── Manager.swift
│   └── PiChat/
│       ├── PiChatApp.swift
│       ├── ContentView.swift
│       ├── ViewModels/
│       │   ├── AgentViewModel.swift
│       │   └── SessionViewModel.swift
│       └── Views/
│           ├── ChatView.swift
│           ├── MessageBubble.swift
│           ├── ReasoningView.swift
│           ├── ToolCallView.swift
│           ├── SettingsView.swift
│           └── SessionListView.swift
├── Tests/
│   ├── CoreTests/
│   ├── ProviderTests/
│   ├── AgentTests/
│   ├── ToolTests/
│   ├── SessionTests/
│   ├── ExtensionTests/
│   ├── UITests/
│   └── PerformanceTests/
└── Package.swift
```
