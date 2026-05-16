# PIChat – Dependencies Summary

## Package Overview

- **Package Name:** PIChat
- **Swift Tools Version:** 6.0
- **Supported Platforms:** macOS 15+, iOS 18+

---

## External Dependencies

**None.** This package does not declare any external (third-party) dependencies. All targets depend only on other targets within the same package.

---

## Products

| Name         | Type        | Target(s)   |
|--------------|-------------|-------------|
| PIChat       | Library     | PIChat      |
| PIChatCLI    | Executable  | PIChatCLI   |

---

## Targets & Internal Dependencies

| Target Name                | Type             | Dependencies          | Path                              |
|---------------------------|------------------|-----------------------|-----------------------------------|
| PIChat                    | Library (target) | — (none)              | `Sources/PiChat`                  |
| PIChatCLI                 | Executable       | PIChat                | `Sources/PiChatCLI`               |
| PIChatTests               | Test             | PIChat                | `Tests/PiChatTests`               |
| PIChatIntegrationTests    | Test             | PIChat                | `Tests/PiChatIntegrationTests`    |

### Notes

- The `PIChat` target excludes `App/PiChatApp.swift` from its sources.
- All targets use **Swift Language Mode v6**.
- The internal dependency graph is linear: `PIChatCLI`, `PIChatTests`, and `PIChatIntegrationTests` all depend on the core `PIChat` library target, which has no dependencies of its own.