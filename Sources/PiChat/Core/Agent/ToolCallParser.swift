import Foundation

private struct ToolCallJSON: Decodable {
    let tool: String
    let arguments: [String: String]

    enum CodingKeys: String, CodingKey {
        case tool, name, arguments
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let t = try? container.decode(String.self, forKey: .tool) {
            tool = t
        } else {
            tool = try container.decode(String.self, forKey: .name)
        }
        arguments = (try? container.decode([String: String].self, forKey: .arguments)) ?? [:]
    }
}

public enum ToolCallParser {
    public static func extract(from text: String) -> [ToolCall] {
        var calls: [ToolCall] = []

        calls.append(contentsOf: extractToolCallsArray(from: text))

        let patterns = ["<tool_call>", "<|function_call|>", "<tool>"]
        let endPatterns = ["</tool_call>", "<|/function_call|>", "</tool>"]

        for (idx, pattern) in patterns.enumerated() {
            let endPattern = endPatterns[idx]
            var searchText = text[...]

            while let start = searchText.range(of: pattern) {
                guard let end = searchText[start.upperBound...].range(of: endPattern) else { break }
                let jsonStr = String(searchText[start.upperBound ..< end.lowerBound])
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                if let data = jsonStr.data(using: .utf8) {
                    struct RawCall: Decodable {
                        let name: String
                        let arguments: [String: JSONValue]?
                        let filePath: String?
                        let command: String?
                    }
                    if let raw = try? JSONDecoder().decode(RawCall.self, from: data) {
                        let args: String
                        if let dict = raw.arguments {
                            args = (try? String(data: JSONEncoder().encode(dict), encoding: .utf8)) ?? "{}"
                        } else {
                            var flat: [String: String] = [:]
                            if let fp = raw.filePath {
                                flat["filePath"] = fp
                            }
                            if let cmd = raw.command {
                                flat["command"] = cmd
                            }
                            args = (try? String(data: JSONEncoder().encode(flat), encoding: .utf8)) ?? "{}"
                        }
                        calls.append(ToolCall(
                            id: "call_\(UUID().uuidString.prefix(8))",
                            name: raw.name,
                            argumentsJSON: args
                        ))
                    }
                }
                searchText = searchText[end.upperBound...]
            }
        }

        return calls
    }

    public static func stripToolCalls(from text: String) -> String {
        var result = text
        let patterns = [
            ("<tool_calls>", "</tool_calls>"),
            ("<tool_call>", "</tool_call>"),
            ("<|function_call|>", "<|/function_call|>"),
            ("<arg_key>", "</arg_key>"),
            ("<arg_value>", "</arg_value>")
        ]
        for (open, close) in patterns {
            while
                let start = result.range(of: open),
                let end = result.range(of: close)
            {
                result.removeSubrange(start.lowerBound ..< end.upperBound)
            }
        }
        // Aggressive: strip any <tool>...</tool> blocks regardless of content
        while let start = result.range(of: "<tool>") {
            if let end = result.range(of: "</tool>", range: start.upperBound ..< result.endIndex) {
                result.removeSubrange(start.lowerBound ..< end.upperBound)
            } else {
                // No closing tag - strip from <tool> to end
                result.removeSubrange(start.lowerBound ..< result.endIndex)
                break
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func containsToolMarkup(_ text: String) -> Bool {
        let markers = [
            "<tool_calls>",
            "</tool_calls>",
            "<tool_call>",
            "</tool_call>",
            "<|function_call|>",
            "<|/function_call|>",
            "<tool>",
            "</tool>",
            "<arg_key>",
            "</arg_key>",
            "<arg_value>",
            "</arg_value>"
        ]
        return markers.contains(where: { text.contains($0) })
    }

    private static func extractToolCallsArray(from text: String) -> [ToolCall] {
        guard
            let start = text.range(of: "<tool_calls>"),
            let end = text.range(of: "</tool_calls>", range: start.upperBound ..< text.endIndex) else { return [] }

        let payload = String(text[start.upperBound ..< end.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = payload.data(using: .utf8) else { return [] }

        struct RawArrayCall: Decodable {
            let arguments: ToolCallArguments
            let id: String?
            let name: String
        }

        enum ToolCallArguments: Decodable {
            case string(String)
            case object([String: JSONValue])

            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let stringValue = try? container.decode(String.self) {
                    self = .string(stringValue)
                } else {
                    self = try .object(container.decode([String: JSONValue].self))
                }
            }

            var jsonString: String {
                switch self {
                case let .string(value):
                    value
                case let .object(value):
                    (try? String(data: JSONEncoder().encode(value), encoding: .utf8)) ?? "{}"
                }
            }
        }

        guard let rawCalls = try? JSONDecoder().decode([RawArrayCall].self, from: data) else { return [] }

        return rawCalls.map { raw in
            ToolCall(
                id: raw.id ?? "call_\(UUID().uuidString.prefix(8))",
                name: raw.name,
                argumentsJSON: raw.arguments.jsonString
            )
        }
    }

    public static func buildToolPrompt(tools: [ToolDefinition]) -> String {
        guard !tools.isEmpty else { return "" }

        var prompt = "\n## Tools\n"
        for tool in tools {
            prompt += "- \(tool.name): \(tool.description)\n"
        }
        prompt += """
        \nTo call a tool, respond with ONLY this line and nothing else:
        <tool>{"name":"tool_name","arguments":{...}}</tool>
        Example: <tool>{"name":"read","arguments":{"filePath":"/x"}}</tool>
        After your tool call, a result will be provided. Then you can continue.
        """
        return prompt
    }

    public static func containsToolDescription(text: String, tools: [ToolDefinition]) -> Bool {
        let hasToolCallMarkup = containsToolMarkup(text)
        if hasToolCallMarkup {
            return false
        }

        let lower = text.lowercased()
        for tool in tools where lower.contains(tool.name.lowercased()) {
            return true
        }
        return false
    }

    // MARK: - Structured parsing

    public struct ParsedToolCall: Sendable {
        public let toolName: String
        public let arguments: [String: String]
    }

    public static func parse(_ input: String) -> ParsedToolCall? {
        // Try JSON first
        if
            let data = input.data(using: .utf8),
            let json = try? JSONDecoder().decode(ToolCallJSON.self, from: data)
        {
            return ParsedToolCall(toolName: json.tool, arguments: json.arguments)
        }
        // Fallback to XML parsing
        return parseXML(input)
    }

    private static func parseXML(_ input: String) -> ParsedToolCall? {
        let patterns = [
            ("<tool>", "</tool>"),
            ("<tool_call>", "</tool_call>"),
            ("<|function_call|>", "<|/function_call|>")
        ]
        for (open, close) in patterns {
            guard
                let start = input.range(of: open),
                let end = input.range(of: close, range: start.upperBound ..< input.endIndex) else { continue }
            let jsonStr = String(input[start.upperBound ..< end.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if
                let data = jsonStr.data(using: .utf8),
                let json = try? JSONDecoder().decode(ToolCallJSON.self, from: data)
            {
                return ParsedToolCall(toolName: json.tool, arguments: json.arguments)
            }
        }
        return nil
    }
}
