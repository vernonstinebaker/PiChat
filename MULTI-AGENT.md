# MULTI-AGENT.md — Multiple Simultaneous Sessions Implementation Plan

## Objective

Enable true concurrent sessions: a user can create a new session (via "+") and start a new conversation while another session's Agent stream is still running, without the first stream being killed.

---

## Instructions for the Implementing Agent

**BEFORE writing any code**, read and comply with ALL instructions in `AGENTS.md` at the project root. In particular:

- Follow the **TDD workflow**: write failing test first, then minimal implementation, then refactor (AGENTS.md:30-33)
- Run **quality gates before every commit**: `swiftlint --strict`, `swiftformat --lint Sources`, `xcodebuild test` (AGENTS.md:36-43)
- Follow **code style**: `@Observable` (not ObservableObject), `@MainActor` on ViewModels, no force-unwraps except in tests (AGENTS.md:14-19)
- Follow **architecture rules**: PIChat framework has zero SwiftUI/UIKit imports (AGENTS.md:22-23)
- One commit per phase, format `phase N: <summary>` (AGENTS.md:64-66)
- Keep messages in sync between the two persistence systems (AgentSession vs AgentViewModel)

---

## Root Cause

`AgentChatView` holds a **single** `@State var viewModel: AgentViewModel?` (line 7). When the user switches sessions or creates a new one:

1. `AgentChatView.loadSelectedSession()` creates a **brand-new** `AgentViewModel`, replacing the old one
2. The old `AgentViewModel` is deallocated
3. The streaming `Task` inside the old ViewModel uses `[weak self]` capture (`AgentViewModel.swift:82`)
4. `self` becomes `nil` → the stream silently exits, partial response is lost

---

## Architecture Change Summary

**Keep `AgentViewModel` instances alive in a cache owned by `AppState`**, keyed by session UUID. When the user switches sessions, the ViewModel for the previously-active session remains alive in the cache; streaming continues uninterrupted. When switching back, the same ViewModel is retrieved from cache.

---

## Phase 1: Cache AgentViewModels in AppState

**Files to modify:**
- `Sources/PiChat/Core/AppState.swift`
- `Tests/PiChatTests/AppStateFactoryTests.swift` (update existing tests if needed)

### 1a. Add cache property to `AppState`

```swift
public var agentViewModels: [UUID: AgentViewModel] = [:]
```

### 1b. Modify `makeAgentViewModel(for session:)` to cache

The existing method at line 114 always creates a new `AgentViewModel`. Change it to:

```swift
public func agentViewModel(for session: AgentSession) -> AgentViewModel {
    if let existing = agentViewModels[session.id] {
        return existing
    }
    let viewModel = makeAgentViewModel(for: resolvedModelID(for: session))
    viewModel.restoreSession(id: session.id, messages: session.messages.map(Message.init))
    agentViewModels[session.id] = viewModel
    return viewModel
}
```

**Keep** the old `makeAgentViewModel(for session:)` method around (it can remain as a private implementation detail or be renamed to `makeAgentViewModelInternal`). The public API should be `agentViewModel(for:)`.

### 1c. Modify `deleteSession(at:)` to clean up cache

At line 178, after removing the session from `sessions`, add:

```swift
agentViewModels.removeValue(forKey: removed.id)
```

This deallocates the ViewModel and kills any running stream (via `[weak self]`). Acceptable behavior — if a user deletes a session, they don't expect streaming to continue.

### 1d. Add streaming-complete callback on AgentViewModel

In `AgentViewModel.swift`, add an optional closure that fires when streaming finishes:

```swift
public var onStreamingComplete: ((AgentViewModel) -> Void)?
```

At line 106-108 (inside `MainActor.run` after `isStreaming = false` and `saveToPersistence()`), add:

```swift
self?.onStreamingComplete?(self)
```

This lets `AppState` know when a session finishes streaming, so it can sync back to the legacy `AgentSession` for accurate sidebar display.

### 1e. Wire the callback in `AppState`

In `agentViewModel(for:)`, set the callback when creating a new ViewModel:

```swift
viewModel.onStreamingComplete = { [weak self] vm in
    guard let self else { return }
    if let session = sessions.first(where: { $0.id == vm.sessionID }) {
        syncLegacySession(session, from: vm)
    }
}
```

Note: `AgentViewModel.sessionID` is currently `private`. Either make it `public private(set)` or add a computed property. Prefer making it `public private(set)` since it's needed for the callback lookup.

### 1f. Test

Write a test in `AppStateFactoryTests.swift` (or a new file `Tests/PiChatTests/MultiSessionTests.swift`) that:

1. Creates `AppState`
2. Calls `agentViewModel(for:)` twice with the same session → verifies same instance returned
3. Calls `agentViewModel(for:)` with a second session → verifies different instance
4. Deletes a session → verifies ViewModel removed from cache
5. Creates a ViewModel, calls `send()` (with a mock provider), then verifies that creating another ViewModel for a different session does NOT affect the first ViewModel's streaming state

---

## Phase 2: Update AgentChatView to Use Cached ViewModels

**Files to modify:**
- `Sources/PiChat/UI/AgentChatView.swift`

### 2a. Modify `loadSelectedSession()` (line 386)

Change from:

```swift
private func loadSelectedSession() {
    guard let session = appState.selectedSession else {
        viewModel = nil
        currentSessionID = nil
        return
    }
    let newViewModel = appState.makeAgentViewModel(for: session)
    viewModel = newViewModel
    currentSessionID = session.id
    if !newViewModel.modelID.isEmpty {
        appState.modelName = newViewModel.modelID
    }
}
```

To:

```swift
private func loadSelectedSession() {
    guard let session = appState.selectedSession else {
        viewModel = nil
        currentSessionID = nil
        return
    }
    let cached = appState.agentViewModel(for: session)
    // Sync cached ViewModel → AgentSession for accurate sidebar display
    appState.syncLegacySession(session, from: cached)
    viewModel = cached
    currentSessionID = session.id
    if !cached.modelID.isEmpty {
        appState.modelName = cached.modelID
    }
}
```

The key changes:
- Use `agentViewModel(for:)` instead of `makeAgentViewModel(for:)` — returns cached or creates
- Always sync before showing, so sidebar (`SessionListView`) sees accurate message counts
- `viewModel` now holds a reference that stays alive when user switches away

### 2b. Verify `sendOrStop()` works correctly

At line 189-214, `sendOrStop()` creates a new ViewModel if `viewModel == nil`:

```swift
if viewModel == nil {
    if let session = appState.selectedSession {
        viewModel = appState.makeAgentViewModel(for: session)
        currentSessionID = session.id
    }
}
```

Change this to use `agentViewModel(for:)` as well:

```swift
if viewModel == nil {
    if let session = appState.selectedSession {
        viewModel = appState.agentViewModel(for: session)  // ← use cached
        currentSessionID = session.id
    } else {
        viewModel = appState.makeAgentViewModel(for: selectedModelName)
    }
}
```

### 2c. Verify `rebuildViewModelPreservingMessages()` (line 461)

This is called when project folder changes. It replaces the ViewModel. Since this is an explicit user action, the old ViewModel messages are explicitly preserved into the new one. This is fine — it should still use `makeAgentViewModel(for:)` because the project context changes need a fresh Agent.

However, it should also update the cache:

```swift
private func rebuildViewModelPreservingMessages() {
    guard let session = appState.selectedSession else { return }
    let existingMessages = viewModel?.messages ?? appState.makeAgentViewModel(for: session).messages
    let newViewModel = appState.makeAgentViewModel(for: session)
    newViewModel.restoreSession(id: session.id, messages: existingMessages)
    if let viewModel {
        newViewModel.temperature = viewModel.temperature
        newViewModel.maxTokens = viewModel.maxTokens
        newViewModel.systemPrompt = viewModel.systemPrompt
    }
    // Update cache with new ViewModel
    appState.agentViewModels[session.id] = newViewModel
    viewModel = newViewModel
    currentSessionID = session.id
    syncSelectedSession()
}
```

### 2d. Test

Write UI tests or unit tests verifying:
1. Select Session A, call `agentViewModel(for: A)` → store reference
2. `loadSelectedSession()` for Session A → `viewModel` is same reference
3. Create Session B, `loadSelectedSession()` for Session B → `viewModel` is B's ViewModel
4. Reference from step 1 is still alive and its `isStreaming` state is unchanged

---

## Phase 3: Edge Cases and Polish

**Files to modify:**
- `Sources/PiChat/Core/AppState.swift`
- `Sources/PiChat/UI/AgentChatView.swift` (minimal changes)
- `Sources/PiChat/Core/ViewModels/AgentViewModel.swift` (sessionID visibility)

### 3a. Make `sessionID` accessible

In `AgentViewModel.swift` line 30, change:

```swift
private var sessionID = UUID()
```

To:

```swift
public private(set) var sessionID = UUID()
```

This lets `syncLegacySession` closure in `AppState` look up the correct session.

### 3b. Clean up finished ViewModels from cache

Add a method to remove ViewModels from the cache once they've finished streaming and the session hasn't been selected for a while. For an MVP, this is optional — memory from idle ViewModels is negligible. But add at least:

```swift
public func evictFinishedViewModel(for sessionID: UUID) {
    guard sessions.first(where: { $0.id == sessionID })?.id != selectedSession?.id else { return }
    agentViewModels.removeValue(forKey: sessionID)
}
```

Call this from the `onStreamingComplete` callback:

```swift
viewModel.onStreamingComplete = { [weak self] vm in
    guard let self else { return }
    if let session = sessions.first(where: { $0.id == vm.sessionID }) {
        syncLegacySession(session, from: vm)
    }
    // Evict from cache if no longer the selected session
    evictFinishedViewModel(for: vm.sessionID)
}
```

Wait — evicting immediately on completion is fine for MVP. The ViewModel has finished its work, messages are synced and persisted. If the user re-selects the session, a fresh ViewModel will be created from persisted messages. This keeps memory usage minimal.

### 3c. Ensure `autoTitleIfNeeded()` in `newSession()` is safe

At line 37-46 of `AppState`, `newSession()` calls `autoTitleIfNeeded()` before creating the new session. This fires an LLM request against the currently-selected session. This is safe — it uses a direct `LLMProvider.stream()`, not the Agent. It runs concurrently and doesn't interact with the Agent or its state.

No changes needed here.

### 3d. Handle `makeAgentProvider` test mode

At line 70-73 of `AppState`, `makeAgentProvider(for:)` checks for `PICHAT_UI_TEST_MODE`. The `UITestProvider` already supports concurrent use (it returns dummy data synchronously). No changes needed.

### 3e. Update `makeAgentViewModel(for: modelID)` for standalone use

The overload at line 84 (`makeAgentViewModel(for modelID: String) -> AgentViewModel`) is used when no session exists (e.g., `sendOrStop()` when `selectedSession` is nil). This should NOT cache the ViewModel since there's no session ID. Keep it as-is.

---

## Phase 4: Integration Tests

**Files to create:**
- `Tests/PiChatTests/MultiSessionTests.swift`

### 4a. Test: Creating a new session doesn't kill streaming session

1. Create `AppState` with a mock provider
2. Get `AgentViewModel` for Session A
3. Call `send()` on Session A's ViewModel
4. Call `newSession()` on AppState
5. Verify the new session was created and selected
6. Verify Session A's ViewModel is still in cache and `isStreaming` is still true

### 4b. Test: Cache hit returns same instance

1. Call `agentViewModel(for:)` with Session A
2. Call `agentViewModel(for:)` with Session A again
3. Verify same object identity

### 4c. Test: Delete session clears cache

1. Call `agentViewModel(for:)` with Session A
2. Delete Session A
3. Verify `agentViewModels[SessionA.id]` is nil

### 4d. Test: Streaming-complete callback syncs session

1. Create `AppState` with a mock provider that returns a single message
2. Get `AgentViewModel` for Session A
3. Call `send()` and await completion
4. Verify `onStreamingComplete` was called
5. Verify `syncLegacySession` updated Session A's messages
6. Verify ViewModel was evicted from cache

---

## Summary of All Changes

| File | Change |
|---|---|
| `Sources/PiChat/Core/AppState.swift` | Add `agentViewModels: [UUID: AgentViewModel]` cache |
| `Sources/PiChat/Core/AppState.swift` | Add `agentViewModel(for:)` method with cache check |
| `Sources/PiChat/Core/AppState.swift` | Update `deleteSession(at:)` to clean up cache |
| `Sources/PiChat/Core/AppState.swift` | Wire `onStreamingComplete` callback in `agentViewModel(for:)` |
| `Sources/PiChat/Core/AppState.swift` | Add `evictFinishedViewModel(for:)` |
| `Sources/PiChat/Core/ViewModels/AgentViewModel.swift` | Make `sessionID` `public private(set)` |
| `Sources/PiChat/Core/ViewModels/AgentViewModel.swift` | Add `onStreamingComplete` closure |
| `Sources/PiChat/Core/ViewModels/AgentViewModel.swift` | Call `onStreamingComplete` after streaming ends |
| `Sources/PiChat/UI/AgentChatView.swift` | `loadSelectedSession()` uses `agentViewModel(for:)` + sync |
| `Sources/PiChat/UI/AgentChatView.swift` | `sendOrStop()` uses `agentViewModel(for:)` |
| `Sources/PiChat/UI/AgentChatView.swift` | `rebuildViewModelPreservingMessages()` updates cache |
| `Tests/PiChatTests/MultiSessionTests.swift` | Multi-session cache, lifecycle, and streaming tests |

---

## Quality Gates

After each phase, run:

```bash
swiftlint --strict
swiftformat --lint Sources
xcodebuild test \
  -project PIChat.xcodeproj \
  -scheme PIChat \
  -destination 'platform=macOS'
```
