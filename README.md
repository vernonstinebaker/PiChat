# PiChat

A beautiful, fast, local-first SwiftUI chat application with powerful Pi-style agentic coding capabilities.
Primary model: Qwen3.6-27B (8-bit) running via MLX on Apple Silicon.

## Features

- Local-first — connects to your local mlx-lm server, zero cloud dependency
- Streaming chat with reasoning/thinking support
- Agentic tool calling with Read, Write, Edit, and Zsh tools
- Session management with branching support
- Pi-style minimalism: small composable tools, trust the model

## Requirements

- macOS 15+ / iOS 18+
- Xcode 16+
- A running [mlx-lm](https://github.com/ml-explore/mlx-examples) server with OpenAI-compatible API

## Building

```bash
# Generate Xcode project
xcodegen generate

# Or build with SPM
swift build
```

## Usage

### GUI
```bash
open PiChat.xcodeproj
# Select the PiChat scheme, build and run
```

### CLI
```bash
swift run PiChatCLI [server_url]
```

## Architecture

```
PiChat/
├── Sources/PiChat/        # Main app target + library
│   ├── App/               # SwiftUI app entry point
│   ├── Core/              # Business logic
│   │   ├── Agent/         # AgentService, AgentSession, Tools
│   │   ├── Providers/     # LLMProvider protocol + implementations
│   │   └── Models/        # ChatMessage, JSONValue, shared types
│   └── UI/                # SwiftUI views
└── Sources/PiChatCLI/     # CLI testing target
```
