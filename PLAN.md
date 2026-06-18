# PiChat Remaining Work — Post-WWDC 2026 Plan

> **China Context**: WWDC 2026 announced Foundation Models and Core AI, but **Siri AI and Apple Intelligence consumer features are not available in China at launch** due to regulatory requirements (CAC). The Foundation Models developer API may compile, but the on-device model weights may not be available to end-users. **The mlx-lm server remains the primary, reliable path for China.** This plan adds Foundation Models as an **optional/experimental provider** only if `LanguageModelSession.isAvailable` returns true at runtime, but does not depend on it. All phases are implementable with the current mlx-lm stack.

---

## Completed Phases (1–32) — Do Not Revisit

- Phase 1: Test Environment Cleanup ✅
- Phase 2: Reliable Session Persistence ✅
- Phase 3: Custom PATH Entries ✅
- Phase 4 (Revised): Initial Workspace Context ✅
- Phase 7: Portable Integration Test Config ✅
- Markdown Rendering (pivoted to `textual` library) ✅
- Phase 29: Conversation history preservation across agent rebuilds ✅
- Phase 30: Local-aware request timeout default ✅
- Phase 31: Context Window Management — per-model detection ✅
- Phase 32: Connection resilience — `OpenAIProvider` retries once on `URLError.networkConnectionLost` ✅

---

## New Phases (33–38)

### Phase 33: Structured Tool Call Parsing — Replace XML/JSON String Parsing with Codable

**Goal**: Make tool call parsing more reliable by replacing regex-based XML parsing with proper Codable structs. This makes PiChat more stable.

**Files**:
- `Sources/PiChat/Agent/ToolCallParser.swift`
- `Tests/PiChatTests/ToolCallParserTests.swift` (create)

**TDD Steps**:

1. **Red**: Add `ToolCallParserTests.swift` with tests that currently fail:
   ```swift
   @Test func parseReadToolCallFromXML() {
       let xml = "<function=read><parameter=path>test.swift</parameter></function>"
       let call = ToolCallParser.parse(xml)
       #expect(call?.toolName == "read")
       #expect(call?.arguments["path"] == "test.swift")
   }
   
   @Test func parseWriteToolCallFromJSON() {
       let json = #"{"tool": "write", "arguments": {"path": "test.swift", "content": "hello"}}"#
       let call = ToolCallParser.parse(json)
       #expect(call?.toolName == "write")
       #expect(call?.arguments["path"] == "test.swift")
   }
   
   @Test func parseInvalidInputReturnsNil() {
       #expect(ToolCallParser.parse("invalid gibberish") == nil)
   }
   ```
   Compile: `swift test --filter ToolCallParserTests`. Should compile but fail (assertions not met).

2. **Green**: Implement `ToolCallParser.parse(_:)` to handle both XML and JSON formats:
   ```swift
   struct ParsedToolCall: Sendable {
       let toolName: String
       let arguments: [String: String]
   }
   
   enum ToolCallParser {
       static func parse(_ input: String) -> ParsedToolCall? {
           // Try JSON first
           if let json = try? JSONDecoder().decode(ToolCallJSON.self, from: Data(input.utf8)) {
               return ParsedToolCall(toolName: json.tool, arguments: json.arguments)
           }
           // Fallback to XML parsing
           return parseXML(input)
       }
       
       private struct ToolCallJSON: Decodable {
           let tool: String
           let arguments: [String: String]
       }
       
       private static func parseXML(_ input: String) -> ParsedToolCall? {
           // Extract function name: <function=NAME>
           // Extract parameters: <parameter=KEY>VALUE</parameter>
       }
   }
   ```
   Run tests until all pass.

3. **Refactor**: Move any inline XML parsing in `Agent.swift` to use `ToolCallParser.parse()`. Ensure `Agent.runLoop` calls `ToolCallParser.parse()` instead of string manipulation.

4. **Verify**:
   ```bash
   swift build
   swift test --filter PiChatTests
   swiftlint --strict
   swiftformat --lint Sources
   ```

**Commit**: `phase 33: Structured tool call parsing with Codable`

---

### Phase 34: Agent Event Loop Performance — Streaming Token Batching

**Goal**: Reduce UI update frequency during streaming to improve perceived performance and reduce CPU usage.

**Files**:
- `Sources/PiChat/Agent/Agent.swift`
- `Sources/PiChat/UI/AgentChatView.swift`
- `Tests/PiChatTests/AgentPerformanceTests.swift` (create)

**TDD Steps**:

1. **Red**: Add `AgentPerformanceTests.swift`:
   ```swift
   @Test func streamBatchingAccumulatesTokens() async throws {
       let provider = TestBatchingProvider()
       let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
       
       var tokens: [String] = []
       for try await event in agent.run(input: "test") {
           if case let .textDelta(text) = event {
               tokens.append(text)
           }
       }
       
       // With batching, tokens should be accumulated in ~16ms windows
       // Expect fewer than N individual .textDelta events
       #expect(tokens.count < 50)
   }
   ```
   Compile fails (TestBatchingProvider doesn't exist).

2. **Green**: Implement token batching in `Agent.swift`:
   ```swift
   private static let batchingInterval: Duration = .milliseconds(16)
   
   private func streamWithBatching(
       provider: Provider,
       ...
   ) async throws {
       var buffer = ""
       let batchingDeadline = ContinuousClock().now + batchingInterval
       
       for try await event in provider.stream(...) {
           switch event {
           case let .textDelta(text):
               buffer += text
               if ContinuousClock().now >= batchingDeadline {
                   yield(.textDelta(buffer))
                   buffer = ""
               }
           default:
               if !buffer.isEmpty {
                   yield(.textDelta(buffer))
                   buffer = ""
               }
               yield(event)
           }
       }
   }
   ```
   Run tests.

3. **Refactor**: Ensure `AgentChatView` still receives `.textDelta` events and updates correctly. The UI should not need changes since the event type is the same.

4. **Verify**:
   ```bash
   swift build
   swift test --filter PiChatTests
   swiftlint --strict
   swiftformat --lint Sources
   ```

**Commit**: `phase 34: Streaming token batching for CPU efficiency`

---

### Phase 35: MCP Client Resilience — Auto-Reconnect and Error Recovery

**Goal**: Make MCP client more stable by handling stdio process crashes, network timeouts, and auto-reconnecting.

**Files**:
- `Sources/PiChat/Agent/Tools/MCPClient.swift`
- `Sources/PiChat/Agent/Tools/MCPClient+Stdio.swift`
- `Tests/PiChatTests/ToolTests/MCPClientTests.swift`

**TDD Steps**:

1. **Red**: Add tests to `MCPClientTests.swift`:
   ```swift
   @Test func stdioProcessRestartOnFailure() async throws {
       let client = MCPClient(command: "/bin/false")
       do {
           _ = try await client.fetchTools()
           #expect(Bool(false), "Should throw")
       } catch {
           // After failure, the client should be able to restart
           // This test verifies the process handle is cleaned up
           #expect(await client.isProcessTerminated())
       }
   }
   
   @Test func httpClientTimeoutRetries() async throws {
       let client = MCPClient(url: URL(string: "http://localhost:99999")!)
       do {
           _ = try await client.fetchTools()
           #expect(Bool(false), "Should throw")
       } catch {
           #expect(error is MCPClientError)
       }
   }
   ```
   
   Add `isProcessTerminated()` property to `MCPClient`.
   Compile fails (properties/methods don't exist).

2. **Green**: Add resilience to `MCPClient`:
   ```swift
   // In MCPClient+Stdio.swift
   func restartStdioProcess() async throws {
       stdioProcess?.terminate()
       try await Task.sleep(for: .milliseconds(100))
       // Restart with same parameters
   }
   
   // In MCPClient.swift
   var isProcessTerminated: Bool {
       get async {
           stdioProcess?.isRunning == false
       }
   }
   ```
   
   Add error recovery in `rpc()`:
   ```swift
   private func rpc(method: String, params: JSONValue, retryCount: Int = 0) async throws -> JSONValue {
       do {
           return try await _rpc(method: method, params: params)
       } catch {
           if retryCount < 1, transport == .stdio {
               try await restartStdioProcess()
               return try await rpc(method: method, params: params, retryCount: retryCount + 1)
           }
           throw error
       }
   }
   ```
   Run tests.

3. **Refactor**: Extract retry logic into a generic `withRetry()` helper if applicable elsewhere.

4. **Verify**:
   ```bash
   swift build
   swift test --filter PiChatTests
   swiftlint --strict
   swiftformat --lint Sources
   ```

**Commit**: `phase 35: MCP client auto-reconnect and error recovery`

---

### Phase 36: Session Context Compaction — Memory Management for Long Sessions

**Goal**: Prevent memory leaks and excessive memory usage during long agent sessions.

**Files**:
- `Sources/PiChat/Agent/AgentSession.swift`
- `Sources/PiChat/Session/SessionCompactor.swift`
- `Tests/PiChatTests/SessionCompactorTests.swift` (create)

**TDD Steps**:

1. **Red**: Add `SessionCompactorTests.swift`:
   ```swift
   @Test func compactsMessagesWhenExceedingWindow() {
       var session = AgentSession()
       for i in 0..<100 {
           session.addMessage(Message(role: .user, content: .text("Message \(i)")))
       }
       
       let compactor = SessionCompactor(maxMessages: 50)
       let compacted = compactor.compact(session.messages)
       
       #expect(compacted.count <= 52) // 50 + 2 (system + latest)
       #expect(compacted.first?.role == .system)
       #expect(compacted.last?.role == .user)
   }
   ```
   Compile fails (SessionCompactor doesn't exist or API is wrong).

2. **Green**: Implement `SessionCompactor`:
   ```swift
   struct SessionCompactor {
       let maxMessages: Int
       let preserveSystem: Bool
       let preserveLatest: Int
       
       func compact(_ messages: [Message]) -> [Message] {
           guard messages.count > maxMessages else { return messages }
           
           var result: [Message] = []
           
           if preserveSystem, let first = messages.first, first.role == .system {
               result.append(first)
           }
           
           let tailCount = preserveLatest
           let tail = messages.suffix(tailCount)
           
           // If there are messages between system and tail, keep a summary
           let middle = messages.dropFirst(result.count).dropLast(tailCount)
           if !middle.isEmpty {
               result.append(Message(role: .system, content: .text("... \(middle.count) messages summarized ...")))
           }
           
           result.append(contentsOf: tail)
           return result
       }
   }
   ```
   
   Wire into `AgentSession`:
   ```swift
   var messages: [Message] {
       didSet {
           if messages.count > 100 {
               let compactor = SessionCompactor(maxMessages: 80)
               messages = compactor.compact(messages)
           }
       }
   }
   ```
   Run tests.

3. **Refactor**: Use `ModelCatalog.resolvedContextWindow()` to determine `maxMessages` dynamically based on the current model's context window, not a hardcoded count.

4. **Verify**:
   ```bash
   swift build
   swift test --filter PiChatTests
   swiftlint --strict
   swiftformat --lint Sources
   ```

**Commit**: `phase 36: Session context compaction for memory management`

---

### Phase 37: Foundation Models Provider (Optional/Experimental)

**Goal**: Add an optional provider that uses Apple's Foundation Models API. **Only activates if available.** Does not affect the existing mlx-lm path.

**Files**:
- `Sources/PiChat/Provider/FoundationModelsProvider.swift` (create)
- `Tests/PiChatTests/FoundationModelsProviderTests.swift` (create)
- `Sources/PiChat/Core/ProviderService.swift`

**TDD Steps**:

1. **Red**: Add `FoundationModelsProviderTests.swift`:
   ```swift
   @Test func providerAvailableOnlyWhenFrameworkIsAvailable() {
       let provider = FoundationModelsProvider()
       // In China, this may be false; test should not crash
       let isAvailable = provider.isAvailable
       #expect(isAvailable == FoundationModelsProvider.checkAvailability())
   }
   
   @Test func streamReturnsEvents() async throws {
       guard FoundationModelsProvider.isAvailable else {
           return // Skip on systems without Foundation Models
       }
       
       let provider = FoundationModelsProvider()
       let stream = provider.stream(
           model: "apple-foundation-model",
           messages: [Message(role: .user, content: .text("Hello"))],
           tools: [],
           options: StreamOptions()
       )
       
       var receivedText = false
       for try await event in stream {
           if case .textDelta = event {
               receivedText = true
           }
           if case .done = event { break }
       }
       #expect(receivedText)
   }
   ```
   
   Add `FoundationModelsProvider.swift` stub:
   ```swift
   import Foundation
   #if canImport(FoundationModels)
   import FoundationModels
   #endif
   
   struct FoundationModelsProvider: Provider {
       let name = "apple-foundation"
       let modelID = "apple-foundation-model"
       
       static var isAvailable: Bool {
           #if canImport(FoundationModels)
           return LanguageModelSession.isAvailable
           #else
           return false
           #endif
       }
       
       func stream(...) -> AsyncThrowingStream<StreamEvent, Error> {
           // Implementation
       }
   }
   ```
   
   Compile fails (API doesn't exist or methods don't match).

2. **Green**: Implement `FoundationModelsProvider`:
   ```swift
   #if canImport(FoundationModels)
   import FoundationModels
   
   struct FoundationModelsProvider: Provider {
       let name = "apple-foundation"
       let modelID = "apple-foundation-model"
       
       static var isAvailable: Bool {
           LanguageModelSession.isAvailable
       }
       
       func stream(
           model: String,
           messages: [Message],
           tools: [ToolDefinition],
           options: StreamOptions
       ) -> AsyncThrowingStream<StreamEvent, Error> {
           AsyncThrowingStream { continuation in
               let session = LanguageModelSession()
               let task = Task {
                   do {
                       let prompt = messages.map { $0.content.asString }.joined(separator: "\n")
                       let stream = session.streamResponse(to: prompt)
                       
                       for try await partial in stream {
                           if let text = partial.content {
                               continuation.yield(.textDelta(text))
                           }
                       }
                       continuation.yield(.done(finishReason: .stop))
                       continuation.finish()
                   } catch {
                       continuation.finish(throwing: error)
                   }
               }
               
               continuation.onTermination = { _ in
                   task.cancel()
               }
           }
       }
   }
   #endif
   ```
   
   Add to `ProviderService.swift`:
   ```swift
   var availableProviders: [ProviderProfile] {
       var providers = [ProviderProfile.local, ...]
       if FoundationModelsProvider.isAvailable {
           providers.append(ProviderProfile(name: "Apple On-Device", baseURL: "foundation-models://local"))
       }
       return providers
   }
   ```
   
   Run tests. If Foundation Models is not available, tests should skip gracefully.

3. **Refactor**: If Foundation Models is available, add structured output support for tool calls. If not available, the provider remains a stub.

4. **Verify**:
   ```bash
   swift build
   swift test --filter PiChatTests
   swiftlint --strict
   swiftformat --lint Sources
   ```

**Commit**: `phase 37: Optional Foundation Models provider (experimental)`

---

### Phase 38: Swift 6.3 Concurrency & Tooling Update

**Goal**: Update PiChat to use Swift 6.3 concurrency improvements. Update build tools to Xcode 27.

**Files**:
- `Package.swift`
- `.swiftformat`
- `project.yml`
- `Sources/PiChat/Provider/SSESession.swift`
- `Sources/PiChat/Agent/Agent.swift`

**TDD Steps**:

1. **Red**: Update `Package.swift`:
   ```swift
   // swift-tools-version: 6.3
   ```
   
   Update `.swiftformat`:
   ```
   --swiftversion 6.3
   ```
   
   Try to build:
   ```bash
   swift build
   ```
   May fail due to strict concurrency changes.

2. **Green**: Audit and fix strict concurrency issues:
   - In `SSESession.swift`, replace `UnsafeContinuation` with `CheckedContinuation` where safety is needed.
   - In `Agent.swift`, ensure all actor-isolated properties are properly guarded.
   - Update `@Observable` ViewModels to use `Swift 6.3` patterns if applicable.
   
   Fix any compiler warnings:
   ```bash
   swift build
   ```
   
   Fix until zero warnings.

3. **Refactor**: Update `project.yml` to use `SWIFT_VERSION: "6.3"` and `deploymentTarget: "27.0"` for macOS 27.
   
   Regenerate project:
   ```bash
   xcodegen generate
   ```

4. **Verify**:
   ```bash
   swift build
   swift test --filter PiChatTests
   xcodebuild build -project PiChat.xcodeproj -scheme PiChatApp -destination 'platform=macOS'
   swiftlint --strict
   swiftformat --lint Sources
   ```

**Commit**: `phase 38: Swift 6.3 and Xcode 27 tooling update`

---

## Verification Checklist (Run After Every Phase)

```bash
# 1. Build
swift build

# 2. Unit tests
swift test --filter PiChatTests

# 3. Integration tests (if server is available)
PICHAT_LOCAL_TEST_SERVER=http://vdsmini:5801 swift test --filter PiChatIntegrationTests

# 4. Lint
swiftlint --strict

# 5. Format
swiftformat --lint Sources

# 6. Xcode build
xcodegen generate
xcodebuild build -project PiChat.xcodeproj -scheme PiChatApp -destination 'platform=macOS'
```

---

## Commit Convention

```
phase N: <summary>
```

---

## Resumption Guide for Agents

If a session is lost, resume from any phase by:

1. Reading the current `PLAN.md`
2. Checking `git status` and `git log --oneline -5` to see which phase was last committed
3. Running the verification checklist for the last completed phase
4. Starting the next phase by writing the failing test first

**If stuck on a phase**:
- Read the test file first to understand the expected behavior
- Read the implementation file that needs changes
- Make minimal changes to pass the test
- Do not skip the verification checklist

**If Foundation Models is not available**:
- Skip Phase 37 (Foundation Models Provider)
- Phase 37 is explicitly marked as optional and does not block other phases
- The core mlx-lm path remains fully functional

---

## China-Specific Notes

- **mlx-lm server** (vdsmini:5801) is the primary provider and is unaffected by WWDC 2026 announcements
- **Foundation Models** may not be available in China. Phase 37 handles this gracefully via `isAvailable` checks
- **Core AI** (custom model infrastructure) may be available in China but requires model conversion. This is out of scope for PiChat since we use mlx-lm
- **Xcode 27** is available globally and can be used for development immediately
- **macOS 27** is available globally but the AI features (Siri AI, Apple Intelligence) are not available in China
- **No network calls to Apple AI servers** are required for PiChat's core functionality
