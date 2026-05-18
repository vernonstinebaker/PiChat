# PIChat Project Dependencies Summary

## Package Information
- **Package Name**: PIChat
- **Swift Tools Version**: 6.0

## Supported Platforms
- macOS v15
- iOS v18

## Products

| Product | Type | Targets |
|---------|------|---------|
| PIChat | Library | PIChat |
| PIChatCLI | Executable | PIChatCLI |

## Targets and Dependencies

### PIChat
- **Type**: Library Target
- **Path**: Sources/PiChat
- **Excludes**: App, UI
- **Swift Language Mode**: Swift 6
- **Dependencies**: None (internal library)

### PIChatCLI
- **Type**: Executable Target
- **Path**: Sources/PiChatCLI
- **Swift Language Mode**: Swift 6
- **Dependencies**: PIChat

### PIChatTests
- **Type**: Test Target
- **Path**: Tests/PIChatTests
- **Swift Language Mode**: Swift 6
- **Dependencies**: PIChat

### PIChatIntegrationTests
- **Type**: Test Target
- **Path**: Tests/PiChatIntegrationTests
- **Swift Language Mode**: Swift 6
- **Dependencies**: PIChat

## Summary

This project has **no external dependencies**. All dependencies are internal:
- `PIChatCLI` depends on the `PIChat` library
- Test targets (`PIChatTests` and `PIChatIntegrationTests`) depend on the `PIChat` library