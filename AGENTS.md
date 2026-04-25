# AGENTS.md — Guidance for AI Coding Agents

## Project identity
- Repo: `vds/PiChat` on `orangepi:3000`
- Bundle ID prefix: `plus.agility`
- Swift 6, macOS 15 / iOS 18 deployment target
- DEVELOPMENT_TEAM: `5UA94R9MZH`

## Philosophy
Pi-style minimalism: prefer small, composable tools over feature bloat.
Prioritize local MLX performance and low latency.
Trust the model — narrow tool surface, no hand-holding validation.

## Code style
- `.swiftlint.yml` + `.swiftformat` (same settings as `llmservercontrol`)
- MVVM with `@Observable` (not ObservableObject)
- All `@Observable` ViewModels are `@MainActor`
- No force-unwraps (`!`) except in test fixtures (`try!`/`!` on static test data)
- Minimal comments — code should be self-documenting

## Architecture rules
1. **PiChatKit has zero SwiftUI/UIKit imports** — pure Foundation + Swift Concurrency
2. **LLMProvider protocol is the central seam** — never pass concrete providers into views
3. **Provider implementations** (`MLXProvider`, `OpenAICompatibleProvider`) conform to `LLMProvider`
4. **Tools** are small, single-purpose functions conforming to `Tool` protocol
5. **AgentService** orchestrates the tool-call loop; `AgentSession` manages state/persistence
6. **Test targets include PiChatApp sources** (minus `@main`) so `@testable import PiChat` works

## TDD workflow
1. Write failing test (red) — compile must fail or assertion must fail
2. Write minimal implementation (green)
3. Refactor — run quality gates

## Quality gates (run before every commit)
```bash
swiftlint --strict
swiftformat --lint Sources
xcodebuild test \
  -project PiChat.xcodeproj \
  -scheme PiChat \
  -destination 'platform=macOS'
```

## Commit conventions
- One commit per phase after all gates pass
- Format: `phase N: <summary>`
- Push to `orangepi:3000` with `git push origin main`

## Key reference files
- `../LLMChat/AGENTS.md` — TDD workflow and architecture rules to mirror
- `../LLMChat/LLMChatKit/Sources/LLMChatKit/Providers/ChatProvider.swift` — LLMProvider protocol pattern
- `../LLMChat/LLMChatKit/Sources/LLMChatKit/Providers/OpenAICompatibleProvider.swift` — SSE streaming pattern
- `../LLMChat/LLMChatKit/Sources/LLMChatKit/Runtime/AgentRuntime.swift` — tool-call loop pattern
- `../LLMChat/LLMChatKit/Sources/LLMChatKit/Runtime/ToolCatalog.swift` — tool catalog protocol
- `../LLMChat/LLMChatKit/Sources/LLMChatKit/Models/Tool.swift` — ToolDefinition/ToolCall types
- `../LLMChat/LLMChatKit/Sources/LLMChatKit/Models/ChatMessage.swift` — Message model pattern
- `../llmservercontrol/project.yml` — XcodeGen pattern to mirror

## Phase 0 — Foundation
- [ ] Create project folder structure
- [ ] Set up `Package.swift` with PiSwift dependency
- [ ] Implement `LLMProvider` protocol
- [ ] Complete `MLXProvider.swift` (full streaming + tool call support for mlx-lm OpenAI-compatible endpoint)
- [ ] Implement basic 4 core tools (`ReadTool`, `WriteTool`, `EditTool`, `ZshTool`)
- [ ] Create `AGENTS.md` with system prompt and sub-agent definitions
- [ ] Basic CLI target (`PiChatCLI`) for quick testing
