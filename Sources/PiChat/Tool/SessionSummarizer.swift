import Foundation

/// Streams an LLM summary of a message slice through the conversation's own
/// provider. Returns nil on any failure so the compactor can fall back to
/// its placeholder instead of blocking the turn.
public struct SessionSummarizer: Sendable {
    public let maxSummaryTokens: Int

    private let provider: any Provider

    public init(provider: any Provider, maxSummaryTokens: Int = 1024) {
        self.provider = provider
        self.maxSummaryTokens = maxSummaryTokens
    }

    public func summarize(_ messages: [Message]) async -> String? {
        guard !messages.isEmpty else { return nil }
        let stream = provider.stream(
            model: provider.modelID,
            messages: [
                Message(role: .system, content: [.text(TextContent(text: Self.summarySystemPrompt))]),
                Message(role: .user, content: [.text(TextContent(text: transcript(messages)))])
            ],
            tools: [],
            options: StreamOptions(temperature: 0.2, maxTokens: maxSummaryTokens)
        )

        var summary = ""
        do {
            for try await event in stream {
                switch event {
                case let .textDelta(text):
                    summary += text
                case .error:
                    return nil
                case .start,
                     .thinkingDelta,
                     .thinkingEnd,
                     .toolCallStart,
                     .toolCallDelta,
                     .toolCallEnd,
                     .usage,
                     .done,
                     .servedModel:
                    break
                }
            }
        } catch {
            return nil
        }

        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static let summarySystemPrompt = """
    You are a session summarizer. Condense the conversation transcript into a compact \
    summary that preserves: the user's goals and constraints, key decisions and their \
    rationale, important file paths, commands, and tool results, and the current task \
    state including unresolved questions. Write in terse prose or bullets. Output only \
    the summary.
    """

    func transcript(_ messages: [Message]) -> String {
        messages
            .map { "\($0.role.rawValue): \($0.contentText)" }
            .joined(separator: "\n\n")
    }
}
