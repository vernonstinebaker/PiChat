import Foundation

public enum ToolCallParser {
    public static func extract(from text: String) -> [ToolCall] {
        var calls: [ToolCall] = []
        var remaining = text[...]

        while let start = remaining.range(of: "<tool_call>") {
            guard let end = remaining[start.upperBound...].range(of: "</tool_call>") else { break }
            let jsonStr = String(remaining[start.upperBound ..< end.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if let data = jsonStr.data(using: .utf8) {
                struct RawCall: Decodable {
                    let name: String
                    let arguments: [String: JSONValue]?
                    let filePath: String? // convenient alias
                    let command: String? // convenient alias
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
            remaining = remaining[end.upperBound...]
        }

        return calls
    }

    public static func stripToolCalls(from text: String) -> String {
        var result = text
        while
            let start = result.range(of: "<tool_call>"),
            let end = result.range(of: "</tool_call>")
        {
            result.removeSubrange(start.lowerBound ..< end.upperBound)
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
        \nTo use a tool, output EXACTLY:
        <tool_call>
        {"name": "\(tools.first?.name ?? "tool")", "arguments": {"arg": "value"}}
        </tool_call>
        After each tool call, stop and wait for the result before continuing.
        """
        return prompt
    }
}
