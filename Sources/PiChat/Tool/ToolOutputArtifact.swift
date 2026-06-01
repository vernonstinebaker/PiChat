import Foundation

/// Threshold above which tool output is stored as an artifact reference
/// rather than inline in the message history.
public let TOOL_OUTPUT_ARTIFACT_THRESHOLD = 64_000

/// Describes a tool output that has been redacted to an artifact.
public struct ToolOutputArtifact: Sendable {
    public let toolCallID: String
    public let toolName: String
    public let byteSize: Int
    public let lineCount: Int
    public let contentHash: String

    public init(toolCallID: String, toolName: String, byteSize: Int, lineCount: Int, contentHash: String) {
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.byteSize = byteSize
        self.lineCount = lineCount
        self.contentHash = contentHash
    }

    /// A short inline summary suitable for inclusion in a Message.
    public var summary: String {
        "[\(toolName) output: \(byteSize) bytes, \(lineCount) lines] "
            + "(artifact: \(contentHash.prefix(8)))"
    }
}

/// Redacts large tool outputs to artifact summaries, keeping full content
/// in the provided cache under a stable key.
public struct ToolOutputArtifactRedactor: Sendable {
    public let threshold: Int

    public init(threshold: Int = TOOL_OUTPUT_ARTIFACT_THRESHOLD) {
        self.threshold = threshold
    }

    /// If the text exceeds the threshold, returns a redacted summary and
    /// stores the full text in `cache`. Otherwise returns the original text.
    public func redact(
        _ text: String,
        toolCallID: String,
        toolName: String,
        cache: ToolOutputCache
    ) async -> String {
        let bytes = text.utf8.count
        guard bytes > threshold else { return text }

        let lines = text.components(separatedBy: "\n").count
        let hash = stableHash(text)
        let artifact = ToolOutputArtifact(
            toolCallID: toolCallID,
            toolName: toolName,
            byteSize: bytes,
            lineCount: lines,
            contentHash: hash
        )
        await cache.set(key: hash, output: ToolOutput(content: text, isError: false))
        return artifact.summary
    }
}

private func stableHash(_ text: String) -> String {
    let data = Data(text.utf8)
    var hash = data.reduce(0) { $0 &+ UInt64($1) }
    hash = hash &* 31 &+ UInt64(data.count)
    return String(format: "%016llx", hash)
}
