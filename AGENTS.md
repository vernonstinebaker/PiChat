# AGENTS.md — Guidance for AI Coding Agents

## Project identity
- Repo: `vds/PiChat` on `orangepi:3000`
- Bundle ID prefix: `plus.agility`
- Swift 6, macOS 26 / iOS 18 deployment target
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
1. **PIChat framework has zero SwiftUI/UIKit imports** — pure Foundation + Swift Concurrency
2. **PIChatApp target** wraps the framework with SwiftUI views; depends on PIChat framework
3. **LLMProvider protocol is the central seam** — never pass concrete providers into views
4. **Provider implementations** (`MLXProvider`, `OpenAICompatibleProvider`) conform to `LLMProvider`
5. **Tools** are small, single-purpose functions conforming to `Tool` protocol
6. **AgentService** orchestrates the tool-call loop; `AgentSession` manages state/persistence
7. **Test targets depend on PIChat framework** — `import PIChat` in tests

## TDD workflow
1. Write failing test (red) — compile must fail or assertion must fail
2. Write minimal implementation (green)
3. Refactor — run quality gates

## Quality gates (run before every commit)
```bash
swiftlint --strict
swiftformat --lint Sources
xcodebuild test \
  -project PIChat.xcodeproj \
  -scheme PIChat \
  -destination 'platform=macOS'
```

## UI test runner (headless, via Lume VM)
```bash
# One-time setup: create macOS VM (IPSW from Apple, ~12GB)
lume create pichat-ui-test --os macos --ipsw latest --cpu 4 --memory 8 --disk-size 50 --display 1200x800
# Complete Setup Assistant:
lume run pichat-ui-test --no-display
lume setup pichat-ui-test

# Run UI tests (headless, shared project dir)
Scripts/run-ui-tests.sh
```
Uses Lume's `--shared-dir` to mount the project read-only. Results copied to `uitest-results.log`.

## Project regeneration
```bash
xcodegen generate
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

## Verified model list (run `SystemPromptTests` before committing)
When adding or updating model support, add a test case to `SystemPromptTests` and verify
the model's format config detection. The following models are verified:

- **US models** (OpenRouter / x.ai / Anthropic)
  - Grok 3.4 (x.ai) — reasoning_content + native tool calls
  - Claude Sonnet 4.6 (OpenRouter / GitHub Copilot) — no reasoning_content, native tool calls
- **Chinese models** (various providers)
  - MiniMax-m2.5, m2.7 (Infini-ai) — reasoning_content + native tool calls
  - DeepSeek-v4-flash (SiliconFlow) — no reasoning_content, native tool calls
  - DeepSeek-v4-pro (DeepSeek) — reasoning_content + native tool calls
  - GLM-5.1 (z.ai) — no reasoning_content, native tool calls
  - GLM-4.x (z.ai) — reasoning_content (inverted) + native tool calls
  - Ling-flash-2.0 (SiliconFlow/InclusionAI) — reasoning_content + native tool calls
  - Kimi-K2.6 (SiliconFlow/Pro/moonshotai) — reasoning_content + native tool calls
  - MiMo-V2.5-Pro (OpenCode Go) — reasoning_content + native tool calls
- **Local models** (MLX / Ollama / etc.)
  - Phi-4 (reasoning) — reasoning_content + native tool calls
  - Qwen3.x — reasoning_content + native tool calls
  - Gemma — no reasoning_content, XML tool calls
  - Default fallback — no reasoning_content, XML tool calls

## Phase 0 — Foundation
- [x] Create project folder structure
- [x] Set up `Package.swift` with PiSwift dependency
- [x] Implement `LLMProvider` protocol
- [x] Complete `MLXProvider.swift` (full streaming + tool call support for mlx-lm OpenAI-compatible endpoint)
- [x] Implement basic 4 core tools (`ReadTool`, `WriteTool`, `EditTool`, `ShellTool`)
- [x] Create `AGENTS.md` with system prompt and sub-agent definitions
- [x] Basic CLI target (`PIChatCLI`) for quick testing
- [x] Xcode project (PIChat framework + PIChatApp + test targets) via XcodeGen
