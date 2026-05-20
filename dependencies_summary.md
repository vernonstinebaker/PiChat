# PIChat Project Dependencies Summary

## Platform Support
- **macOS**: v15
- **iOS**: v18

## Products
| Name | Type |
|------|------|
| PIChat | Library |
| PIChatCLI | Executable |

## Targets & Dependencies

| Target | Type | Dependencies |
|--------|------|--------------|
| PIChat | Library | None (core library) |
| PIChatCLI | Executable Target | PIChat |
| PIChatTests | Test Target | PIChat |
| PIChatIntegrationTests | Test Target | PIChat |

## Summary
This project has **no external dependencies**. It is a self-contained Swift package with:
- 1 core library target (`PIChat`)
- 1 executable target (`PIChatCLI`)
- 2 test targets

All dependencies are internal to the package, with test targets depending on the core `PIChat` library.