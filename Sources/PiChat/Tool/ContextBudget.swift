import Foundation

/// Rough per-schema token cost of a serialized tool definition in the
/// request's `tools` array. Measured against builtin definitions; only used
/// for budget math, never billing.
let estimatedSchemaOverheadTokens = 100

/// Extracts the server's true context limit from a context-length error.
/// Servers advertise model *capability* in their catalogs while enforcing a
/// smaller configured KV cache, so the only authoritative number is the one
/// in the rejection itself.
func parseContextLengthLimit(_ text: String) -> Int? {
    let lowered = text.lowercased()
    if
        lowered.contains("context length")
        || lowered.contains("context window")
        || lowered.contains("context_length"),
        let match = text.firstMatch(of: /(?i)context (length|window)\D{0,24}(\d+)/)
    {
        return Int(match.2)
    }
    // Local servers name the KV cache rather than the context window:
    // "prompt has 26853 tokens but the configured local KV cache limit is 24576".
    if lowered.contains("kv cache limit"), let match = text.firstMatch(of: /(?i)kv cache limit\D{0,24}(\d+)/) {
        return Int(match.1)
    }
    return nil
}

/// Hard pre-flight guarantee that a request fits the context budget. Runs
/// after compaction when the calibrated estimate still exceeds the window:
/// compaction folds history but preserves the recent tail verbatim, so a
/// single oversized tool result or tool-call payload can only be handled by
/// eliding or truncating content. Degrades the model-facing context only —
/// the transcript is the caller's record and stays untouched.
public enum ContextClamp {
    /// Messages at the end of the conversation kept verbatim before any
    /// eliding starts; mirrors the compactor's `preserveRecentCount`.
    private static let tailCount = 6
    /// Floor for truncated tool results.
    private static let toolResultFloor = 400
    /// Floor for truncated text blocks.
    private static let textFloor = 2000

    public static func clamped(_ messages: [Message], toBudget budget: Int) -> [Message] {
        guard budget > 0 else { return messages }
        if totalEstimated(messages) <= budget {
            return messages
        }

        var result = elidingPreTailToolCallArguments(messages)
        if totalEstimated(result) <= budget {
            return result
        }

        result = truncatingToolResults(result)
        if totalEstimated(result) <= budget {
            return result
        }

        return truncatingTextBlocks(result)
    }

    static func totalEstimated(_ messages: [Message]) -> Int {
        messages.reduce(0) { $0 + $1.estimatedTokens }
    }

    /// Replaces tool-call arguments older than the preserved tail with a
    /// stub. The block (id, name) survives so tool-call/tool-result pairing
    /// stays intact; the payload lives on disk or can be re-run.
    private static func elidingPreTailToolCallArguments(_ messages: [Message]) -> [Message] {
        guard messages.count > tailCount else { return messages }
        let cutoff = messages.count - tailCount
        var result = messages
        for index in 0 ..< cutoff where messages[index].role != .system {
            result[index].content = messages[index].content.map { block in
                guard case let .toolCall(call) = block else { return block }
                let elidedTokens = Message(role: .assistant, content: [block]).estimatedTokens
                return .toolCall(ToolCallBlock(
                    id: call.id,
                    name: call.name,
                    arguments: [
                        "elided": .string("\(elidedTokens) tokens elided; re-run the tool to see them")
                    ]
                ))
            }
        }
        return result
    }

    private static func truncatingToolResults(_ messages: [Message]) -> [Message] {
        mappingTextBlocks(messages) { message, text in
            guard message.role == .tool, text.utf8.count > toolResultFloor else { return text }
            return truncated(text, floor: toolResultFloor)
        }
    }

    /// Last resort: floor-truncate long text blocks in user/assistant
    /// messages. The system prompt and the newest message stay verbatim.
    private static func truncatingTextBlocks(_ messages: [Message]) -> [Message] {
        mappingTextBlocks(messages) { message, text in
            guard
                message.role != .system,
                message.id != messages.last?.id,
                text.utf8.count > textFloor else { return text }
            return truncated(text, floor: textFloor)
        }
    }

    private static func mappingTextBlocks(
        _ messages: [Message],
        transform: (Message, String) -> String
    ) -> [Message] {
        var result = messages
        for index in messages.indices {
            result[index].content = messages[index].content.map { block in
                guard case var .text(text) = block else { return block }
                text.text = transform(messages[index], text.text)
                return .text(text)
            }
        }
        return result
    }

    private static func truncated(_ text: String, floor: Int) -> String {
        let kept = text.prefix(floor)
        return "\(kept)\n[truncated \(text.utf8.count - kept.utf8.count) characters]"
    }
}
