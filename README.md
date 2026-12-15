# PiChat

Local-first SwiftUI chat with Pi-style agentic coding tools. Connect to a local model proxy, stream replies with reasoning/thinking support, and call small composable tools (Read, Grep, Write, Edit, Shell).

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
- A running [mlx-lm](https://github.com/ml-explore/mlx-examples) server or another OpenAI-compatible local proxy

## Building

```bash
swift build
make lint        # SwiftLint (strict) + SwiftFormat check
make check       # SwiftPM + Xcode app build
make test        # Unit tests (PiChatTests)
make dead-code   # Periphery dead-code scan
Scripts/release.sh  # Release build, verify, install to /Applications, launch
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

## License and support

This project is licensed under the MIT License (see LICENSE). The software is provided "as is", without warranty of any kind, including merchantability or fitness for a particular purpose. There is no guarantee of ongoing development, maintenance, or support.
