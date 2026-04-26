# PIChat – Project Completion Plan

**Goal**: Build a beautiful, fast, local-first SwiftUI chat application with powerful Pi-style agentic coding capabilities.  
Primary model: **Qwen3.6-27B (8-bit)** running via MLX on Mac Mini M4 Pro.  
Philosophy: Minimalist like NullClaw + Pi, but fully native Swift/SwiftUI with zero cloud dependency by default.

## Phase 0 – Foundation
- [x] Create project folder structure
- [x] Set up `Package.swift` (PiSwift dependency dropped — not needed, our implementation supersedes it)
- [x] Implement `LLMProvider` protocol
- [x] Complete `MLXProvider.swift` (full streaming + tool call support for mlx-lm OpenAI-compatible endpoint)
- [x] Implement basic 4 core tools (`ReadTool`, `WriteTool`, `EditTool`, `ZshTool`)
- [x] Create `AGENTS.md` with system prompt and sub-agent definitions
- [x] Basic CLI target (`PIChatCLI`) for quick testing
- [x] Xcode project (PIChat framework + PIChatApp + test targets) via XcodeGen

## Phase 1 – Core Agent Engine
- [x] Finish `AgentService.swift` (orchestration, streaming, error handling)
- [x] Implement `AgentSession.swift` (persistent sessions, history, context window management)
- [x] Tool calling pipeline with proper parsing and execution
- [x] Sub-agent support via Markdown (AGENTS.md style)
- [x] Context compaction / summarization when approaching token limits
- [x] Session save/load (JSON or .pichat format)

## Phase 2 – User Interface (SwiftUI)
- [x] `ChatView.swift` – Modern chat interface with message bubbles, streaming text, expandable tool calls
- [x] `SessionListView.swift` – Sidebar with sessions, rename and delete
- [x] `AgentTraceView.swift` – Detailed thought process / tool call visualization
- [x] Project folder picker + automatic context injection
- [x] Settings screen (server URL, temperature, max tokens)
- [x] Model selector dropdown with local/remote separation and favorites
- [x] Keyboard shortcuts (Cmd+Return to send)

## Phase 3 – Polish & Production Features
- [x] Multi-modal support (image input via base64 + OpenAI vision format)
- [x] Custom tool registration system (users can add new Swift tools at runtime)
- [ ] In-app terminal pane (SwiftTerm)
- [x] Export / import sessions
- [x] Syntax highlighting in code blocks
- [x] Dark/Light mode + accent color support
- [x] Error recovery and graceful degradation

## Phase 4 – Advanced / Future
- [ ] In-process MLX inference (when mlx-swift bindings are mature)
- [ ] Voice input / output (Speech framework)
- [ ] Global hotkey + menubar agent mode
- [ ] Plugin system for community tools
- [ ] iPad / Vision Pro support
- [ ] Performance profiling and optimizations for 64GB M4 Pro

## Success Criteria
- Feels significantly better than PiApp (native, fast, local-first)
- Excellent performance with Qwen3.6-27B-8bit
- Maintains Pi/NullClaw minimalist philosophy (small tool surface, trust the model)
- Clean, maintainable Swift code with good documentation
- Easy to extend and contribute to

## Agent Instructions for Completing This Plan
- Always follow Pi-style minimalism: prefer small, composable tools over large feature bloat.
- Prioritize local MLX performance and low latency.
- Use modern Swift 6 + strict concurrency.
- Write clear, documented code with proper error handling.
- When in doubt, make the UI delightful and the agent reliable.

**Status**: Phases 0–3 substantially complete (39 tests, 9 suites). Outstanding: multi-modal (needs PiSwift upstream fix), terminal pane (Phase 4), Phase 4 future items.
