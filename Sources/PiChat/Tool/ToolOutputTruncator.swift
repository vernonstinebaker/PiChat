import Foundation

/// Truncates tool output strings to prevent context-window bloat and OOM.
/// When truncation triggers and the output contains an error-marker line,
/// that signature line is preserved at the top so failures stay diagnosable.
public struct ToolOutputTruncator: Sendable {
    /// Maximum bytes for a tool result before truncation.
    public let maxBytes: Int
    /// Maximum lines for a tool result before truncation.
    public let maxLines: Int

    private static let errorMarkers = [
        "error:",
        "failed:",
        "traceback (most recent call last)",
        "assertionerror",
        "exception:"
    ]

    private static let maxSignatureLength = 180

    public init(maxBytes: Int = 1_000_000, maxLines: Int = 2000) {
        self.maxBytes = maxBytes
        self.maxLines = maxLines
    }

    /// Truncate the given string if it exceeds size limits.
    ///
    /// - Returns: The original string if within limits, otherwise a truncated
    ///   version with a `\n\n... (truncated: N bytes, M lines)` suffix. When
    ///   the output contains an error-marker line, the result is prefixed
    ///   with `key: <line>` so the failure cause survives truncation.
    public func truncate(_ text: String) -> String {
        let bytes = text.utf8.count
        let lines = text.components(separatedBy: "\n").count

        let overBytes = bytes > maxBytes
        let overLines = lines > maxLines

        guard overBytes || overLines else { return text }

        var result = text
        if overLines {
            let allLines = result.components(separatedBy: "\n")
            result = allLines.prefix(maxLines).joined(separator: "\n")
        }
        if result.utf8.count > maxBytes {
            var endIndex = result.endIndex
            while
                result[result.startIndex ..< endIndex].utf8.count > maxBytes,
                endIndex > result.startIndex
            {
                result.formIndex(before: &endIndex)
            }
            result = String(result[result.startIndex ..< endIndex])
        }

        let truncatedBytes = bytes
        let truncatedLines = lines
        result += "\n\n... (truncated: \(truncatedBytes) bytes, \(truncatedLines) lines)"

        if let signature = Self.errorSignature(in: text) {
            result = "\(signature)\n\n\(result)"
        }
        return result
    }

    private static func errorSignature(in text: String) -> String? {
        let lowercasedMarkers = errorMarkers.map { $0.lowercased() }
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let lowercased = trimmed.lowercased()
            guard lowercasedMarkers.contains(where: { lowercased.contains($0) }) else { continue }
            if trimmed.utf8.count <= maxSignatureLength {
                return "key: \(trimmed)"
            }
            let prefix = String(trimmed.prefix(maxSignatureLength - 8))
            return "key: \(prefix)…"
        }
        return nil
    }
}
