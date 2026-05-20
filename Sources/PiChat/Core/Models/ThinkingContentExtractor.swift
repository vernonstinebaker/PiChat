import Foundation

public enum ThinkingContentExtractor {
    public struct Result: Equatable, Sendable {
        public let thinking: String
        public let mainContent: String
        public let hasThinking: Bool

        public init(thinking: String, mainContent: String, hasThinking: Bool) {
            self.thinking = thinking
            self.mainContent = mainContent
            self.hasThinking = hasThinking
        }
    }

    public static func extract(from content: String) -> Result {
        if
            let start = content.range(of: "<think>"),
            let end = content.range(of: "</think>")
        {
            let thinking = String(content[start.upperBound ..< end.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let main = String(content[end.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Result(thinking: thinking, mainContent: main, hasThinking: true)
        }

        if let end = content.range(of: "</think>") {
            let thinking = String(content[content.startIndex ..< end.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let main = String(content[end.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Result(thinking: thinking, mainContent: main, hasThinking: true)
        }

        if let start = content.range(of: "<think>") {
            let thinking = String(content[start.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Result(thinking: thinking, mainContent: "", hasThinking: !thinking.isEmpty)
        }

        return Result(thinking: "", mainContent: content, hasThinking: false)
    }

    public static func extractStreaming(from content: String) -> Result {
        if
            let start = content.range(of: "<think>"),
            let end = content.range(of: "</think>")
        {
            let thinking = String(content[start.upperBound ..< end.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let main = String(content[end.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Result(thinking: thinking, mainContent: main, hasThinking: true)
        }

        if let start = content.range(of: "<think>") {
            let thinking = String(content[start.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Result(thinking: thinking, mainContent: "", hasThinking: !thinking.isEmpty)
        }

        if let end = content.range(of: "</think>") {
            let thinking = String(content[..<end.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let main = String(content[end.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Result(thinking: thinking, mainContent: main, hasThinking: !thinking.isEmpty)
        }

        return Result(thinking: "", mainContent: content, hasThinking: false)
    }
}
