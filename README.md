# PiChat

A local-first SwiftUI chat application with Pi-style agentic coding tools.
Primary local model: `mlx-community/Qwen3.6-27B-4bit` via the 5801 proxy.

## Features

- Local-first — connects to your local mlx-lm / 5801 proxy, zero required cloud dependency
- Streaming chat with reasoning/thinking support
- Agentic tool calling with Read, Grep, Write, Edit, and Shell
- Session list with import/export
- Pi-style minimalism: small composable tools, trust the model

`FoundationModelsProvider` is experimental and does not support tools.

## Requirements

- macOS 26+
- Xcode that ships Swift 6.3
- A running [mlx-lm](https://github.com/ml-explore/mlx-examples) server or the local 5801 proxy

## Building

```bash
xcodegen generate
# or
swift build
```

## Usage

### GUI

```bash
open PiChat.xcodeproj
# Select the PiChatApp scheme, build and run
```

### CLI

```bash
swift run PiChatCLI [server_url] [model_id]
```

## Architecture

```
Sources/PiChat/          # Foundation + Swift Concurrency framework (no SwiftUI)
  App/ + UI/             # compiled only into PiChatApp
Sources/PiChatCLI/       # REPL
```
