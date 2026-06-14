import Foundation

extension Agent {
    func recentToolResults(for calls: [ToolCall]) -> [String] {
        let ids = Set(calls.map(\.id))
        return messages.reversed().compactMap { message -> String? in
            guard message.role == .tool, let id = message.toolCallID, ids.contains(id) else { return nil }
            let text = message.contentText.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }.reversed()
    }

    func errorPrefixed(_ content: String) -> String {
        content.localizedCaseInsensitiveContains("error:") ? content : "Error: \(content)"
    }
}

struct ToolStructuredError: LocalizedError {
    let message: String

    var errorDescription: String? {
        message
    }
}
