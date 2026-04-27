import Foundation

public enum ToolCallParser {
    public static func extract(from text: String) -> [ToolCall] {
        var calls: [ToolCall] = []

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
        let patterns = [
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
        let hasToolCallMarkup = text.contains("<tool>")
            || text.contains("<tool_call>")
            || text.contains("<|function_call|>")
            || text.contains("<arg_key>")
        if hasToolCallMarkup { return false }

        let lower = text.lowercased()
        for tool in tools where lower.contains(tool.name.lowercased()) {
            return true
        }
        return false
    }
}
