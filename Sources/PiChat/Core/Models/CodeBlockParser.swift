import Foundation

public enum CodeBlockParser {
    public static func parse(_ input: String) -> ParsedContent {
        guard !input.isEmpty else { return ParsedContent(blocks: []) }

        var blocks: [ContentBlock] = []
        var currentText = ""
        var inFencedBlock = false
        var fenceLanguage = ""
        var fenceContent = ""
        var i = input.startIndex

        while i < input.endIndex {
            let remaining = input[i...]

            if !inFencedBlock, remaining.hasPrefix("```") {
                if !currentText.isEmpty {
                    blocks.append(ContentBlock(kind: .text, content: currentText))
                    currentText = ""
                }

                let afterFence = remaining.dropFirst(3)
                let newlineIdx = afterFence.firstIndex(of: "\n") ?? afterFence.endIndex
                fenceLanguage = String(afterFence[afterFence.startIndex ..< newlineIdx])
                    .trimmingCharacters(in: .whitespaces)
                inFencedBlock = true
                fenceContent = ""

                if newlineIdx == afterFence.endIndex {
                    blocks.append(ContentBlock(kind: .code(fenceLanguage), content: ""))
                    return ParsedContent(blocks: blocks)
                }
                i = afterFence.index(after: newlineIdx)
                continue
            }

            if inFencedBlock, remaining.hasPrefix("```") {
                blocks.append(ContentBlock(
                    kind: .code(fenceLanguage),
                    content: fenceContent.trimmingCharacters(in: .newlines)
                ))
                inFencedBlock = false
                fenceLanguage = ""
                fenceContent = ""
                i = input.index(i, offsetBy: 3)
                continue
            }

            if inFencedBlock {
                fenceContent.append(remaining.first!)
            } else {
                if remaining.hasPrefix("`"), !remaining.dropFirst().hasPrefix("``") {
                    if !currentText.isEmpty {
                        blocks.append(ContentBlock(kind: .text, content: currentText))
                        currentText = ""
                    }
                    let afterTick = remaining.dropFirst()
                    if let closingTick = afterTick.firstIndex(of: "`") {
                        let inlineContent = String(afterTick[afterTick.startIndex ..< closingTick])
                        blocks.append(ContentBlock(kind: .inlineCode, content: inlineContent))
                        i = afterTick.index(after: closingTick)
                        continue
                    }
                }
                currentText.append(remaining.first!)
            }
            i = input.index(after: i)
        }

        if !currentText.isEmpty {
            blocks.append(ContentBlock(kind: .text, content: currentText))
        }

        return ParsedContent(blocks: blocks)
    }
}

public struct ParsedContent: Sendable, Equatable {
    public let blocks: [ContentBlock]

    public init(blocks: [ContentBlock]) {
        self.blocks = blocks
    }
}

public struct ContentBlock: Sendable, Equatable {
    public let kind: BlockKind
    public let content: String

    public init(kind: BlockKind, content: String) {
        self.kind = kind
        self.content = content
    }
}

public enum BlockKind: Sendable, Equatable {
    case text
    case inlineCode
    case code(String)
}
