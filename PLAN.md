# PIChat – Project Completion Plan

**Goal**: Build a beautiful, fast, local-first SwiftUI chat application with powerful Pi-style agentic coding capabilities.  
Primary model: **Qwen3.6-27B (8-bit)** running via MLX on Mac Mini M4 Pro.  
Philosophy: Minimalist like NullClaw + Pi, but fully native Swift/SwiftUI with zero cloud dependency by default.

## Phase 0 – Foundation (Current Priority)
- [ ] Create project folder structure
- [ ] Set up `Package.swift` with PiSwift dependency
- [ ] Implement `LLMProvider` protocol
- [ ] Complete `MLXProvider.swift` (full streaming + tool call support for mlx-lm OpenAI-compatible endpoint)
- [ ] Implement basic 4 core tools (`ReadTool`, `WriteTool`, `EditTool`, `BashTool`)
- [ ] Create `AGENTS.md` with system prompt and sub-agent definitions
- [ ] Basic CLI target (`PIChatCLI`) for quick testing

## Phase 1 – Core Agent Engine
- [ ] Finish `AgentService.swift` (orchestration, streaming, error handling)
- [ ] Implement `AgentSession.swift` (persistent sessions, branching, history, context window management)
- [ ] Tool calling pipeline with proper parsing and execution
- [ ] Sub-agent support via Markdown (AGENTS.md style)
- [ ] Context compaction / summarization when approaching token limits
- [ ] Session save/load (JSON or .pichat format)

## Phase 2 – User Interface (SwiftUI)
- [ ] `ChatView.swift` – Modern chat interface with message bubbles, streaming text, expandable tool calls
- [ ] `SessionListView.swift` – Sidebar with sessions, branching tree view
- [ ] `AgentTraceView.swift` – Detailed thought process / tool call visualization (like Claude Artifacts or Cursor)
- [ ] Project folder picker + automatic context injection
- [ ] Settings screen (MLX server URL, model name, temperature, max tokens, theme, etc.)
- [ ] Keyboard shortcuts and macOS menu bar integration

## Phase 3 – Polish & Production Features
- [ ] Multi-modal support (image input via Vision + PiSwift)
- [ ] Custom tool registration system (users can add new Swift tools at runtime)
- [ ] In-app terminal pane (SwiftTerm)
- [ ] Export / import sessions
- [ ] Syntax highlighting in code blocks
- [ ] Dark/Light mode + accent color support
- [ ] Error recovery and graceful degradation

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

**Status**: Phase 0 is partially done. Focus on completing MLXProvider + tools first.
