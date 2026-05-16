# Dependencies Summary - PIChat

## Overview
- **Package Name:** PIChat
- **Swift Tools Version:** 6.0
- **Platforms:** macOS 15+, iOS 18+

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
**None** - This package has no external package dependencies.

## Notes
- All targets use Swift Language Mode 6
- The main `PIChat` target excludes `App/PiChatApp.swift`
- The CLI tool depends on the core PIChat library
