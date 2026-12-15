# AGENTS.md — Guidance for AI Coding Agents

## Project identity
- Repo: `PiChat` (self-hosted remote)
- Bundle ID prefix: `plus.agility`
- Swift 6, macOS 26 deployment target
- DEVELOPMENT_TEAM: `TEAMID`

## Philosophy
Pi-style minimalism: prefer small, composable tools over feature bloat.
Prioritize local MLX performance and low latency.
Trust the model — narrow tool surface, no hand-holding validation.
MCP catalogues are delivered on demand (keyword filter + mcp_list), never
eagerly. External evidence: Alier et al. 2026 (arXiv:2608.08654) — scaffolding
cost dominates MCP vs CLI; eager catalogues were 3× on-demand delivery.
Scaffolding scales with the model: frontier models get a descriptive runtime
prompt, a context meter and self-managed context; local/weaker models get short
guidance and earlier compaction. Evidence: Zeng et al. 2026, Freehand
(arXiv:2612.02442) — minimal harnesses win on frontier models and lose on
weaker ones.
Project `AGENTS.md` is untrusted input: sub-agent definitions load only after
the user trusts the folder.

## Code style
- `.swiftlint.yml` + `.swiftformat` (same settings as `llmservercontrol`), with strict anti-slop structural limits (`cyclomatic_complexity: 10/15`, `nesting: 2/3`, `file_length: 350/500`, `type_body_length: 200/300`, `function_body_length: 60/100`, `closure_body_length: 30/60`, `function_parameter_count: 5/6`, `force_unwrapping: error`, `discouraged_optional_boolean`, and ` -- <reason>` required for any `swiftlint:disable`)
- Model state machines with discriminated-union `enum`s (associated values) and exhaustive `switch`es rather than optional-property bags or `default:` catch-alls
- MVVM with `@Observable` (not ObservableObject)
- All `@Observable` ViewModels are `@MainActor`
- No force-unwraps (`!`) except in test fixtures (`try!`/`!` on static test data)
- Minimal comments — code should be self-documenting

## Architecture rules
1. **PiChat framework has zero SwiftUI imports** — pure Foundation + Swift Concurrency
2. **App target** (`PiChatApp` target, product named `PiChat`) wraps the
   framework with SwiftUI views; depends on PiChat framework
3. **`Provider` protocol is the central seam** — never pass concrete providers into views
4. **`OpenAIProvider`** is the canonical provider, conforming to `Provider`
5. **Tools** are small, single-purpose functions conforming to `Tool` protocol
6. **`Agent`** orchestrates the tool-call loop; **`AgentSession`** manages state/persistence
7. **Test targets depend on PiChat framework** — `import PiChat` in tests

## TDD workflow
1. Write failing test (red) — compile must fail or assertion must fail
2. Write minimal implementation (green)
3. Refactor — run quality gates

## Quality gates (run before every commit)
```bash
make lint        # swiftlint --strict, swiftformat --lint Sources, disable-reason check
make check       # swift build + xcodebuild build -scheme PiChatApp
make test        # swift test --filter PiChatTests --no-parallel
make dead-code   # Scripts/periphery-scan.sh (uses DerivedData index store for project.xcproj)

# Optional full Xcode coverage report:
xcodebuild test \
  -project PiChat.xcodeproj \
  -scheme PiChat \
  -destination 'platform=macOS' \
  -enableCodeCoverage YES \
  -resultBundlePath /tmp/PiChat.xcresult
xcrun xccov view --report /tmp/PiChat.xcresult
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

## Xcode project file
`PiChat.xcodeproj` was migrated off XcodeGen to the Xcode 27.2 JSON format. `project.xcproj` is
the source of truth — edit it directly (no UUID wrangling), then canonicalize with
`xcprojformatter --update PiChat.xcodeproj`. For settings, targets, and groups prefer the
`xcodeproj` CLI. Full reference: workspace root `AGENTS.md`.

## Release / deploy
```bash
Scripts/release.sh   # Release build → verify → install to /Applications → launch
```
See `RELEASE.md` for the procedure and the scheme/testability constraint behind it.

## Commit conventions
- One commit per phase after all gates pass
- Format: `phase N: <summary>`
- Push to the configured remote with `git push origin main`

## Key reference files
- `../LLMChat/AGENTS.md` — TDD workflow and architecture rules to mirror
- `../LLMChat/LLMChatKit/Sources/LLMChatKit/Providers/ChatProvider.swift` — LLMProvider protocol pattern
- `../LLMChat/LLMChatKit/Sources/LLMChatKit/Providers/OpenAICompatibleProvider.swift` — SSE streaming pattern
- `../LLMChat/LLMChatKit/Sources/LLMChatKit/Runtime/AgentRuntime.swift` — tool-call loop pattern
- `../LLMChat/LLMChatKit/Sources/LLMChatKit/Runtime/ToolCatalog.swift` — tool catalog protocol
- `../LLMChat/LLMChatKit/Sources/LLMChatKit/Models/Tool.swift` — ToolDefinition/ToolCall types
- `../LLMChat/LLMChatKit/Sources/LLMChatKit/Models/ChatMessage.swift` — Message model pattern

## Verified model list (run `SystemPromptTests` before committing)
When adding or updating model support, add a test case to `SystemPromptTests` and verify
the model's format config detection. The following models are verified.

The full regression matrix lives in `Tests/PiChatIntegrationTests/RequestedModelMatrixTests.swift`
and is the source of truth for which catalog models are exercised end-to-end.  When a newer
version of a model becomes available on the local 5801 proxy, prefer it (e.g. M3 over M2.5).

Model IDs use the provider-prefixed format served by the local 5801 proxy
(e.g. `Openrouter/x-ai/grok-4.3`, `OpenCode Go/minimax-m3`). All catalog and local
models route through `.local` (`localhost:5801`).

- **US models** (OpenRouter / x.ai / Anthropic)
  - Grok 4.3 (`Openrouter/x-ai/grok-4.3`) — OpenRouter does not pass `include_reasoning`; no reasoning_content on this route
  - Grok 4.20 (`Openrouter/x-ai/grok-4.20`) — same as 4.3 via OpenRouter
  - Claude Sonnet 4.6 (`Openrouter/anthropic/claude-sonnet-4.6`) — no reasoning_content, native tool calls
- **Chinese models** (various providers via local proxy)
  - MiniMax-M3 (`Nvidia/minimaxai/minimax-m3`, `OpenCode Go/minimax-m3`, `Openrouter/minimax/minimax-m3`) — no reasoning_content via these proxy routes
  - DeepSeek-v4-flash (`Openrouter/deepseek/deepseek-v4-flash`) — native tool calls
  - DeepSeek-v4-pro (`OpenCode Go/deepseek-v4-pro`) — reasoning_content + native tool calls
  - GLM-5.1 (`z.AI/glm-5.1`) — reasoning_content + native tool calls when `include_reasoning` is sent
  - GLM-4.x (`z.AI/glm-4.*`) — reasoning_content (inverted) + native tool calls
  - Kimi-K2.6 (`Openrouter/moonshotai/kimi-k2.6`) — no reasoning_content via OpenRouter
  - MiMo-V2.5-Pro (`Xiaomi MiMo/mimo-v2.5-pro`) — reasoning_content + native tool calls
- **Local models** (verified 2026-08-16; all dynamic, fetched from server)
  - Canonical local test set: `AtomicChat/ornith-9b-MLX-8bit`, all
    `lmstudio-community/*`, `mlx-community/Muse-Glimmer-30B-4bit`,
    `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit`,
    `mlx-community/Qwen3.6-27B-4bit`, `mlx-community/Qwen3.8-27B-4bit`,
    `mlx-community/gemma-4-12B-it-8bit`, `mlx-community/gemma-4-31b-it-4bit`,
    `prism-ml/Ternary-Bonsai-8B-mlx-2bit`.  `om0*` voice models are excluded.
  - GLM-4.7-Flash (`lmstudio-community/GLM-4.7-Flash-MLX-6bit`) — prompt-dependent
    reasoning_content; tool calls arrive as unclosed `<tool_call>name<arg_key>…`
    markup in content (parsed client-side), not native tool_calls deltas
  - Phi-4 (`lmstudio-community/Phi-4-*-MLX-*`) — reasoning_content + tool calls
  - Qwen3.8 (`mlx-community/Qwen3.8-27B-4bit`) — no reasoning_content; tool calls
    arrive as unclosed `<tool_call><function=name><parameter=key>…` markup
  - Muse-Glimmer (`mlx-community/Muse-Glimmer-30B-4bit`) — prompt-dependent
    reasoning_content
  - Nemotron local routes — content only, no reasoning_content
  - Qwen3.6 (`mlx-community/Qwen3.6-27B-4bit`) — no reasoning_content; tool calls
    arrive as `<tool_call><function=name><parameter=key>…` markup (restored from
    upstream 2026-08-16 after shard corruption)
  - Gemma 4.x (`gemma-4-*`) — local routes do not emit reasoning_content
  - Gemma 2/3 (`gemma-2-*`, `gemma-3-*`) — no reasoning_content, XML tool calls
  - Default fallback — no reasoning_content, XML tool calls

### Running the model regression suite
```bash
export PICHAT_DEEPSEEK_API_KEY="sk-..."
export PICHAT_ATLASCLOUD_API_KEY="apikey-..."
swift test \
  --filter "RequestedModelMatrixChatTests|RequestedModelMatrixAgentTests|RequestedModelReasoningSemanticsTests|RequestedReferenceCanonicalPromptTests|LiveModelTests"
```

## Skills

Apple-published agent skills are installed in `~/.agents/skills/` (exported from Xcode 27 with `xcrun agent skills export`) and are auto-discovered by OpenCode. Load the relevant skill before working in its area — do not rely on training memory for these topics.

- **`swiftui-whats-new-27`** — SDK 27 SwiftUI changes. **Read before fixing any SwiftUI compile error after an SDK bump** — `@State` became a macro and the obvious fix is wrong (`references/state-macro.md`). Also `reorderable()` drag-to-reorder, `swipeActions()` outside `List`, toolbar overflow/visibility, `sheet(item:)` dialogs, `AsyncImage` caching.
- **`swiftui-specialist`** — Idiomatic SwiftUI — dataflow, `@Observable` invalidation, Environment/`@Entry`, animation, `ForEach`/`List` row identity, localization, soft-deprecated APIs.
- **`building-document-based-swiftui-applications`** — Document-based SwiftUI apps — `Document` protocol, `DocumentGroup`, `DocumentReader`/`DocumentWriter`, `FileWrapper`, package documents, undo registration (autosave does not work without it), migration off `FileDocument`/`ReferenceFileDocument`.
- **`device-interaction`** — Verify UI on device or simulator — screenshots, UI hierarchy, touch interactions. Use when asked to confirm a UI change actually works.
- **`modernize-tests`** — Modernize tests — migrate XCTest to Swift Testing and adopt current patterns (`@Suite`, `@Test`, `#expect`).
- **`audit-xcode-security-settings`** — Audit and enable Xcode security build settings — compiler warnings, static analyzer checkers, Enhanced Security (pointer authentication, memory tagging, typed allocators, checked pointer arithmetic).
