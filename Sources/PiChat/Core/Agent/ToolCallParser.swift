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
                // A missing closing tag (verified on the GLM-4.7 local route,
                // finish_reason=stop) is treated as closing at end of stream.
                let body: String
                if let end = searchText[start.upperBound...].range(of: endPattern) {
                    body = String(searchText[start.upperBound ..< end.lowerBound])
                    searchText = searchText[end.upperBound...]
                } else {
                    body = String(searchText[start.upperBound...])
                    searchText = searchText[searchText.endIndex...]
                }
                let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)

                if let call = parseJSONBodyCall(trimmedBody) {
                    calls.append(call)
                } else if pattern != "<tool>", let call = parseBareNameCall(trimmedBody) {
                    calls.append(call)
                } else if pattern != "<tool>", let call = parseFunctionNameCall(trimmedBody) {
                    calls.append(call)
                }
            }
        }

        calls.append(contentsOf: parseGemmaSpecialTokenCalls(from: text))
        calls.append(contentsOf: parseAtemCalls(from: text))

        return calls
    }

    /// Parses gemma-4's `<|tool_call>call:name{json-ish args}<tool_call|>` —
    /// the opening token is `<|tool_call>` (no closing bar) and the terminator
    /// is `<tool_call|`; the body uses `call:name{key:"value"}` syntax.
    private static func parseGemmaSpecialTokenCalls(from text: String) -> [ToolCall] {
        var calls: [ToolCall] = []
        var searchText = text[...]
        let open = "<|tool_call>"
        let close = "<tool_call|"
        while let start = searchText.range(of: open) {
            let body: String
            if let end = searchText[start.upperBound...].range(of: close) {
                body = String(searchText[start.upperBound ..< end.lowerBound])
                searchText = searchText[end.upperBound...]
            } else {
                body = String(searchText[start.upperBound...])
                searchText = searchText[searchText.endIndex...]
            }
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("call:") else { continue }
            let callBody = String(trimmed.dropFirst("call:".count))
            guard let braceOpen = callBody.firstIndex(of: "{") else { continue }
            let name = String(callBody[..<braceOpen]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let argsString = String(callBody[braceOpen...])
            calls.append(makeCall(name: name, arguments: parseLooseJSONPairs(argsString)))
        }
        return calls
    }

    /// Parses Muse-Glimmer's XML-namespaced
    /// `<atem:invoke name="..."><atem:parameter name="k">v</atem:parameter>`.
    private static func parseAtemCalls(from text: String) -> [ToolCall] {
        var calls: [ToolCall] = []
        var searchText = text[...]
        let invoke = "<atem:invoke"
        while let start = searchText.range(of: invoke) {
            let remainder = searchText[start.upperBound...]
            guard
                let nameOpen = remainder.range(of: "name=\""),
                let nameClose = remainder.range(
                    of: "\"",
                    range: nameOpen.upperBound ..< remainder.endIndex
                ) else { break }
            let name = String(remainder[nameOpen.upperBound ..< nameClose.lowerBound])
            guard !name.isEmpty else {
                searchText = remainder[nameClose.upperBound...]
                continue
            }

            var arguments: [String: String] = [:]
            var rest = remainder[nameClose.upperBound...]
            while
                let paramOpen = rest.range(of: "<atem:parameter"),
                let paramNameOpen = rest.range(of: "name=\"", range: paramOpen.upperBound ..< rest.endIndex),
                let paramNameClose = rest.range(of: "\"", range: paramNameOpen.upperBound ..< rest.endIndex),
                let paramTagClose = rest.range(of: ">", range: paramNameClose.upperBound ..< rest.endIndex)
            {
                let key = String(rest[paramNameOpen.upperBound ..< paramNameClose.lowerBound])
                // A stream cut at max_tokens can end inside the closing tag —
                // treat end of stream as the parameter terminator.
                let value: String
                if
                    let paramClose = rest.range(
                        of: "</atem:parameter>",
                        range: paramTagClose.upperBound ..< rest.endIndex
                    )
                {
                    value = String(rest[paramTagClose.upperBound ..< paramClose.lowerBound])
                    rest = rest[paramClose.upperBound...]
                } else {
                    value = String(rest[paramTagClose.upperBound...])
                    rest = rest[rest.endIndex...]
                }
                var cleanedValue = value
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                // Drop a trailing truncated tag fragment (e.g. "</atem" cut at
                // max_tokens): everything after the last '<' when no '>' follows.
                if
                    let lastOpen = cleanedValue.lastIndex(of: "<"),
                    !cleanedValue[lastOpen...].contains(">")
                {
                    cleanedValue = String(cleanedValue[..<lastOpen])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !key.isEmpty, !cleanedValue.isEmpty {
                    arguments[key] = cleanedValue
                }
                if rest.isEmpty {
                    break
                }
            }

            if let invokeClose = rest.range(of: "</atem:invoke>") {
                rest = rest[invokeClose.upperBound...]
            }
            searchText = rest
            calls.append(makeCall(name: name, arguments: arguments))
        }
        return calls
    }

    /// Extracts `key:"value"` (or `key:value`) pairs from a brace-delimited
    /// body that may not be strict JSON. gemma wraps string values in `<|"|>`
    /// escape tokens — those are normalized to plain quotes first.
    private static func parseLooseJSONPairs(_ body: String) -> [String: String] {
        let normalized = body.replacingOccurrences(of: #"<|"|>"#, with: "\"")
        guard let innerStart = normalized.firstIndex(of: "{") else { return [:] }
        var inner = normalized[innerStart...]
        if let close = inner.firstIndex(of: "}") {
            inner = normalized[innerStart ..< close]
        }
        var pairs: [String: String] = [:]
        for pair in inner.dropFirst().split(separator: ",") {
            let cleaned = pair.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let colon = cleaned.firstIndex(of: ":") else { continue }
            let key = cleaned[..<colon]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            let value = cleaned[cleaned.index(after: colon)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !key.isEmpty {
                pairs[key] = value
            }
        }
        return pairs
    }

    private static func makeCall(name: String, arguments: [String: String]) -> ToolCall {
        let args = (try? String(data: JSONEncoder().encode(arguments), encoding: .utf8)) ?? "{}"
        return ToolCall(
            id: "call_\(UUID().uuidString.prefix(8))",
            name: name,
            argumentsJSON: args
        )
    }

    private static func parseJSONBodyCall(_ body: String) -> ToolCall? {
        guard let data = body.data(using: .utf8) else { return nil }
        struct RawCall: Decodable {
            let name: String
            let arguments: [String: JSONValue]?
            let filePath: String?
            let command: String?
        }
        guard let raw = try? JSONDecoder().decode(RawCall.self, from: data) else { return nil }
        if let dict = raw.arguments {
            let args = (try? String(data: JSONEncoder().encode(dict), encoding: .utf8)) ?? "{}"
            return ToolCall(
                id: "call_\(UUID().uuidString.prefix(8))",
                name: raw.name,
                argumentsJSON: args
            )
        }
        var flat: [String: String] = [:]
        if let fp = raw.filePath {
            flat["filePath"] = fp
        }
        if let cmd = raw.command {
            flat["command"] = cmd
        }
        return makeCall(name: raw.name, arguments: flat)
    }

    /// Parses `name<arg_key>k</arg_key><arg_value>v</arg_value>` bodies — the
    /// format several local models emit natively.
    private static func parseBareNameCall(_ body: String) -> ToolCall? {
        guard let firstArg = body.range(of: "<arg_key>") else { return nil }
        let name = body[..<firstArg.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("<") else { return nil }

        var arguments: [String: String] = [:]
        var rest = body[firstArg.lowerBound...]
        while
            let keyOpen = rest.range(of: "<arg_key>"),
            let keyClose = rest.range(of: "</arg_key>", range: keyOpen.upperBound ..< rest.endIndex),
            let valueOpen = rest.range(of: "<arg_value>", range: keyClose.upperBound ..< rest.endIndex),
            let valueClose = rest.range(of: "</arg_value>", range: valueOpen.upperBound ..< rest.endIndex)
        {
            let key = rest[keyOpen.upperBound ..< keyClose.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(rest[valueOpen.upperBound ..< valueClose.lowerBound])
            if !key.isEmpty {
                arguments[key] = value
            }
            rest = rest[valueClose.upperBound...]
        }
        guard !arguments.isEmpty else { return nil }
        return makeCall(name: name, arguments: arguments)
    }

    /// Parses `<function=name><parameter=key>value</parameter>` bodies — the
    /// Qwen local-route format (frequently without the closing `</tool_call>`).
    private static func parseFunctionNameCall(_ body: String) -> ToolCall? {
        guard let fnOpen = body.range(of: "<function=") else { return nil }
        guard
            let fnClose = body.range(of: ">", range: fnOpen.upperBound ..< body.endIndex) else { return nil }
        let name = String(body[fnOpen.upperBound ..< fnClose.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("<") else { return nil }

        var arguments: [String: String] = [:]
        var rest = body[fnClose.upperBound...]
        while
            let paramOpen = rest.range(of: "<parameter="),
            let paramTagClose = rest.range(of: ">", range: paramOpen.upperBound ..< rest.endIndex),
            let paramClose = rest.range(of: "</parameter>", range: paramTagClose.upperBound ..< rest.endIndex)
        {
            let key = rest[paramOpen.upperBound ..< paramTagClose.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let value = rest[paramTagClose.upperBound ..< paramClose.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty {
                arguments[key] = value
            }
            rest = rest[paramClose.upperBound...]
        }
        guard !arguments.isEmpty else { return nil }
        return makeCall(name: name, arguments: arguments)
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
        // Unclosed <tool_call> at end of stream: the call was parsed, so strip
        // from the marker to end.
        while let start = result.range(of: "<tool_call>") {
            if let end = result.range(of: "</tool_call>", range: start.upperBound ..< result.endIndex) {
                result.removeSubrange(start.lowerBound ..< end.upperBound)
            } else {
                result.removeSubrange(start.lowerBound ..< result.endIndex)
                break
            }
        }
        // gemma special-token calls and Muse-Glimmer atem calls
        for (open, close) in [("<|tool_call>", "<tool_call|>"), ("<atem:function_calls>", "</atem:function_calls>")] {
            while let start = result.range(of: open) {
                if let end = result.range(of: close, range: start.upperBound ..< result.endIndex) {
                    result.removeSubrange(start.lowerBound ..< end.upperBound)
                } else {
                    result.removeSubrange(start.lowerBound ..< result.endIndex)
                    break
                }
            }
        }
        if let start = result.range(of: "<atem:invoke") {
            if let end = result.range(of: "</atem:invoke>", range: start.upperBound ..< result.endIndex) {
                result.removeSubrange(start.lowerBound ..< end.upperBound)
            } else {
                result.removeSubrange(start.lowerBound ..< result.endIndex)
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
