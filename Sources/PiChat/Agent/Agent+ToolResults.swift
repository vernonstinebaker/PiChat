import Foundation

extension Agent {
    func handleToolResult(
        call: ToolCall,
        result: Result<ToolOutput, Error>,
        truncator: ToolOutputTruncator,
        artifactRedactor: ToolOutputArtifactRedactor,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async {
        let eventResult: Result<String, Error> = switch result {
        case let .success(output):
            if output.isError {
                .failure(ToolError.executionFailed(ToolStructuredError(message: output.content)))
            } else {
                .success(output.content)
            }
        case let .failure(error):
            .failure(error)
        }
        continuation.yield(.toolExecutionEnd(
            toolCallID: call.id,
            toolName: call.name,
            result: eventResult
        ))

        var contentText: String = switch result {
        case let .success(output):
            truncator.truncate(output.isError ? errorPrefixed(output.content) : output.content)
        case let .failure(error):
            truncator.truncate("Error: \(error.localizedDescription)")
        }
        contentText = await artifactRedactor.redact(
            contentText,
            toolName: call.name,
            cache: artifactCache
        )

        let toolMessage = Message(
            role: .tool,
            content: [.text(TextContent(text: contentText))],
            toolCallID: call.id,
            toolName: call.name
        )
        messages.append(toolMessage)
        continuation.yield(.messageStart(toolMessage))
        continuation.yield(.messageEnd(toolMessage))
    }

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

private let builtinEmissionOrder = [
    "read",
    "grep",
    "write",
    "edit",
    "shell",
    "context",
    "mcp_list",
    "delegate_to_agent"
]

func rankToolDefinitions(_ definitions: [ToolDefinition]) -> [ToolDefinition] {
    definitions.sorted { lhs, rhs in
        let lhsMCP = lhs.name.contains("__")
        let rhsMCP = rhs.name.contains("__")
        if lhsMCP != rhsMCP {
            return !lhsMCP
        }
        if !lhsMCP {
            let leftRank = builtinEmissionOrder.firstIndex(of: lhs.name) ?? Int.max
            let rightRank = builtinEmissionOrder.firstIndex(of: rhs.name) ?? Int.max
            if leftRank != rightRank {
                return leftRank < rightRank
            }
        }
        return lhs.name < rhs.name
    }
}

func isValidToolCallIdentity(id: String, name: String) -> Bool {
    !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

func encodeToolCallArguments(_ args: [String: JSONValue]) -> String {
    guard let data = try? JSONEncoder().encode(args) else { return "{}" }
    return String(data: data, encoding: .utf8) ?? "{}"
}

func parseArgumentsJSON(_ json: String) -> [String: JSONValue] {
    guard
        let data = json.data(using: .utf8),
        let dict = try? JSONDecoder().decode([String: JSONValue].self, from: data) else
    {
        return [:]
    }
    return dict
}
