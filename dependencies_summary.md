# PIChat - Dependencies Summary

## Project Overview
- **Package Name:** PIChat
- **Swift Tools Version:** 6.0
- **Platforms:** macOS 15+, iOS 18+
- **Swift Language Mode:** v6

## Products
| Product | Type | Target |
|---------|------|--------|
| PIChat | Library | PIChat |
| PIChatCLI | Executable | PIChatCLI |

## Targets
| Target | Type | Dependencies | Path |
|--------|------|-------------|------|
| PIChat | Library | None | Sources/PiChat |
| PIChatCLI | Executable | PIChat | Sources/PiChatCLI |
| PIChatTests | Test | PIChat | Tests/PiChatTests |
| PIChatIntegrationTests | Test | PIChat | Tests/PiChatIntegrationTests |

## External Dependencies
**None** - This package has no external third-party dependencies.

## Target Structure
```
PIChat (Library)
├── Path: Sources/PiChat
├── Excludes: App/PiChatApp.swift
└── Language: Swift 6

PIChatCLI (Executable)
├── Path: Sources/PiChatCLI
├── Depends on: PIChat
└── Language: Swift 6

PIChatTests (Test)
├── Path: Tests/PiChatTests
├── Depends on: PIChat
└── Language: Swift 6

PIChatIntegrationTests (Test)
├── Path: Tests/PiChatIntegrationTests
├── Depends on: PIChat
└── Language: Swift 6
```
