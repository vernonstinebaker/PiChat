import Foundation

public enum ToolCallParser {
    public static func extract(from text: String) -> [ToolCall] {
        var calls: [ToolCall] = []

        let patterns = ["<tool_call>", "<|function_call|>"]
        let endPatterns = ["</tool_call>", "<|/function_call|>"]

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
                            if let fp = raw.filePath { flat["filePath"] = fp }
                            if let cmd = raw.command { flat["command"] = cmd }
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
        let pairs = [
            ("<tool_call>", "</tool_call>"),
            ("<|function_call|>", "<|/function_call|>")
        ]
        for (open, close) in pairs {
            while
                let start = result.range(of: open),
                let end = result.range(of: close)
            {
                result.removeSubrange(start.lowerBound ..< end.upperBound)
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func buildToolPrompt(tools: [ToolDefinition]) -> String {
        guard !tools.isEmpty else { return "" }

        var prompt = "\nYou have access to the following tools:\n\n"
        for tool in tools {
            prompt += "- \(tool.name): \(tool.description)\n"
        }
        prompt += """
        \nWhen you need to use a tool, you MUST respond with ONLY a function call in this exact format:
        <tool_call>
        {"name": "tool_name", "arguments": {...}}
        </tool_call>

        After the tool call, STOP. The tool result will be provided.
        Do NOT describe what you will do. Actually CALL the tool.
        You MUST use tools when they are needed - do not just explain what you would do.
        """
        return prompt
    }
}
