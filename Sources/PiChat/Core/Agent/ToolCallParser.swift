import Foundation

private extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

private struct ToolCallJSON: Decodable {
    let tool: String
    let arguments: [String: String]
    enum CodingKeys: String, CodingKey { case tool, name, arguments }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tool = try c.decodeIfPresent(String.self, forKey: .tool) ?? c.decode(String.self, forKey: .name)
        arguments = (try? c.decode([String: String].self, forKey: .arguments)) ?? [:]
    }
}

private struct RawBodyCall: Decodable {
    let name: String
    let arguments: [String: JSONValue]?
    let filePath, command: String?
}

private struct RawArrayCall: Decodable {
    let arguments: ToolCallArguments
    let id: String?
    let name: String
}

private enum ToolCallArguments: Decodable {
    case string(String)
    case object([String: JSONValue])
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { self = .string(s) } else {
            self = try .object(c.decode([String: JSONValue].self))
        }
    }

    var jsonString: String {
        switch self {
        case let .string(value): value
        case let .object(value): encodeJSON(value)
        }
    }
}

private func encodeJSON(_ value: some Encodable) -> String {
    (try? String(data: JSONEncoder().encode(value), encoding: .utf8)) ?? "{}"
}

private func decodeJSON<T: Decodable>(_ type: T.Type, from string: String) -> T? {
    try? JSONDecoder().decode(type, from: Data(string.utf8))
}

public enum ToolCallParser {
    public struct ParsedToolCall: Sendable {
        public let toolName: String
        public let arguments: [String: String]
    }

    public static func extract(from text: String) -> [ToolCall] {
        var calls = extractToolCallsArray(from: text)
        let patterns = [
            ("<tool_call>", "</tool_call>"), ("<|function_call|>", "<|/function_call|>"), ("<tool>", "</tool>")
        ]
        for (open, close) in patterns {
            let bodies = extractTagBodies(in: text, open: open, close: close)
            calls += bodies.compactMap { parseTagBody($0.trimmed, allowFallback: open != "<tool>") }
        }
        calls += parseGemmaSpecialTokenCalls(from: text)
        calls += parseAtemCalls(from: text)
        return calls
    }

    public static func stripToolCalls(from text: String) -> String {
        let stripped = stripBlocks(in: text, pairs: markupPairs, stripUnclosed: false)
        return stripBlocks(in: stripped, pairs: aggressiveMarkupPairs, stripUnclosed: true).trimmed
    }

    public static func containsToolMarkup(_ text: String) -> Bool {
        markupMarkers.contains(where: text.contains)
    }

    public static func buildToolPrompt(tools: [ToolDefinition]) -> String {
        guard !tools.isEmpty else { return "" }
        let list = tools.map { "- \($0.name): \($0.description)\n" }.joined()
        return "\n## Tools\n" + list + """
        \nTo call a tool, respond with ONLY this line and nothing else:
        <tool>{"name":"tool_name","arguments":{...}}</tool>
        Example: <tool>{"name":"read","arguments":{"filePath":"/x"}}</tool>
        After your tool call, a result will be provided. Then you can continue.
        """
    }

    public static func parse(_ input: String) -> ParsedToolCall? {
        guard let json = decodeJSON(ToolCallJSON.self, from: input) else { return parseXML(input) }
        return ParsedToolCall(toolName: json.tool, arguments: json.arguments)
    }
}

private extension ToolCallParser {
    static let markupPairs: [(open: String, close: String)] = [
        ("<tool_calls>", "</tool_calls>"), ("<tool_call>", "</tool_call>"), ("<|function_call|>", "<|/function_call|>"),
        ("<arg_key>", "</arg_key>"), ("<arg_value>", "</arg_value>")
    ]
    static let aggressiveMarkupPairs: [(open: String, close: String)] = [
        ("<tool>", "</tool>"), ("<tool_call>", "</tool_call>"), ("<|tool_call>", "<tool_call|>"),
        ("<atem:function_calls>", "</atem:function_calls>"), ("<atem:invoke", "</atem:invoke>")
    ]
    static let markupMarkers = markupPairs.flatMap { [$0.open, $0.close] } + ["<tool>", "</tool>"]
    static func stripBlocks(in text: String, pairs: [(open: String, close: String)], stripUnclosed: Bool) -> String {
        var result = text
        for (open, close) in pairs {
            while let start = result.range(of: open) {
                guard let end = result.range(of: close, range: start.upperBound ..< result.endIndex) else {
                    if stripUnclosed { result.removeSubrange(start.lowerBound ..< result.endIndex) }
                    break
                }
                result.removeSubrange(start.lowerBound ..< end.upperBound)
            }
        }
        return result
    }

    static func extractTagBodies(in text: String, open: String, close: String) -> [Substring] {
        var bodies: [Substring] = []
        var remaining = text[...]
        while let start = remaining.range(of: open) {
            let tail = remaining[start.upperBound...]
            guard let end = tail.range(of: close) else {
                bodies.append(tail)
                break
            }
            bodies.append(remaining[start.upperBound ..< end.lowerBound])
            remaining = remaining[end.upperBound...]
        }
        return bodies
    }

    static func parseTagBody(_ body: String, allowFallback: Bool) -> ToolCall? {
        if let call = parseJSONBodyCall(body) { return call }
        return allowFallback ? parseBareNameCall(body) ?? parseFunctionNameCall(body) : nil
    }
}

private extension ToolCallParser {
    static func parseJSONBodyCall(_ body: String) -> ToolCall? {
        guard let raw = decodeJSON(RawBodyCall.self, from: body) else { return nil }
        if let dict = raw.arguments { return ToolCall(id: callID(), name: raw.name, argumentsJSON: encodeJSON(dict)) }
        let flat = ["filePath": raw.filePath, "command": raw.command].compactMapValues { $0 }
        return makeCall(name: raw.name, arguments: flat)
    }

    static func parseLooseJSONPairs(_ body: String) -> [String: String] {
        let normalized = body.replacingOccurrences(of: #"<|"|>"#, with: "\"")
        guard let start = normalized.firstIndex(of: "{") else { return [:] }
        let end = normalized[start...].firstIndex(of: "}") ?? normalized.endIndex
        let quotes = CharacterSet(charactersIn: "\"'")
        return normalized[start ..< end].dropFirst().split(separator: ",").reduce(into: [:]) { pairs, pair in
            let parts = pair.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return }
            let key = parts[0].trimmed.trimmingCharacters(in: quotes)
            if !key.isEmpty { pairs[key] = parts[1].trimmed.trimmingCharacters(in: quotes) }
        }
    }

    static func parseGemmaSpecialTokenCalls(from text: String) -> [ToolCall] {
        extractTagBodies(in: text, open: "<|tool_call>", close: "<tool_call|>").compactMap { body in
            let callBody = body.trimmed.dropFirst(5)
            guard body.trimmed.hasPrefix("call:"), let braceOpen = callBody.firstIndex(of: "{") else { return nil }
            let name = callBody[..<braceOpen].trimmed
            guard !name.isEmpty else { return nil }
            return makeCall(name: name, arguments: parseLooseJSONPairs(String(callBody[braceOpen...])))
        }
    }
}

private extension ToolCallParser {
    static func parseAtemCalls(from text: String) -> [ToolCall] {
        var calls: [ToolCall] = []
        var searchText = text[...]
        while let start = searchText.range(of: "<atem:invoke") {
            let remainder = searchText[start.upperBound...]
            guard
                let open = remainder.range(of: "name=\""),
                let quoteEnd = remainder.range(of: "\"", range: open.upperBound ..< remainder.endIndex) else { break }
            let name = String(remainder[open.upperBound ..< quoteEnd.lowerBound])
            guard !name.isEmpty else {
                searchText = remainder[quoteEnd.upperBound...]
                continue
            }
            let (arguments, rest) = parseAtemParameters(in: remainder[quoteEnd.upperBound...])
            let invokeClose = rest.range(of: "</atem:invoke>")
            searchText = invokeClose.map { rest[$0.upperBound...] } ?? rest
            calls.append(makeCall(name: name, arguments: arguments))
        }
        return calls
    }

    static func parseAtemParameters(in initial: Substring) -> (arguments: [String: String], remainder: Substring) {
        var arguments: [String: String] = [:]
        var rest = initial
        while
            let paramOpen = rest.range(of: "<atem:parameter"),
            let nameOpen = rest.range(of: "name=\"", range: paramOpen.upperBound ..< rest.endIndex),
            let nameClose = rest.range(of: "\"", range: nameOpen.upperBound ..< rest.endIndex),
            let tagClose = rest.range(of: ">", range: nameClose.upperBound ..< rest.endIndex)
        {
            let key = String(rest[nameOpen.upperBound ..< nameClose.lowerBound])
            let tail = rest[tagClose.upperBound...]
            let close = tail.range(of: "</atem:parameter>")
            var value = (close.map { String(tail[..<$0.lowerBound]) } ?? String(tail)).trimmed
            if let i = value.lastIndex(of: "<"), !value[i...].contains(">") { value = String(value[..<i]).trimmed }
            if !key.isEmpty, !value.isEmpty { arguments[key] = value }
            rest = close.map { rest[$0.upperBound...] } ?? rest[rest.endIndex...]
        }
        return (arguments, rest)
    }
}

private extension ToolCallParser {
    static func parseBareNameCall(_ body: String) -> ToolCall? {
        guard let firstArg = body.range(of: "<arg_key>") else { return nil }
        let name = body[..<firstArg.lowerBound].trimmed
        guard !name.isEmpty, !name.contains("<") else { return nil }
        var arguments: [String: String] = [:]
        var rest = body[firstArg.lowerBound...]
        while
            let keyOpen = rest.range(of: "<arg_key>"),
            let keyClose = rest.range(of: "</arg_key>", range: keyOpen.upperBound ..< rest.endIndex),
            let valueOpen = rest.range(of: "<arg_value>", range: keyClose.upperBound ..< rest.endIndex),
            let valueClose = rest.range(of: "</arg_value>", range: valueOpen.upperBound ..< rest.endIndex)
        {
            let key = rest[keyOpen.upperBound ..< keyClose.lowerBound].trimmed
            if !key.isEmpty { arguments[key] = String(rest[valueOpen.upperBound ..< valueClose.lowerBound]) }
            rest = rest[valueClose.upperBound...]
        }
        guard !arguments.isEmpty else { return nil }
        return makeCall(name: name, arguments: arguments)
    }

    static func parseFunctionNameCall(_ body: String) -> ToolCall? {
        guard
            let open = body.range(of: "<function="),
            let close = body.range(of: ">", range: open.upperBound ..< body.endIndex) else { return nil }
        let name = body[open.upperBound ..< close.lowerBound].trimmed
        guard !name.isEmpty, !name.contains("<") else { return nil }
        var arguments: [String: String] = [:]
        var rest = body[close.upperBound...]
        while
            let paramOpen = rest.range(of: "<parameter="),
            let tagClose = rest.range(of: ">", range: paramOpen.upperBound ..< rest.endIndex),
            let paramClose = rest.range(of: "</parameter>", range: tagClose.upperBound ..< rest.endIndex)
        {
            let key = rest[paramOpen.upperBound ..< tagClose.lowerBound].trimmed
            let value = rest[tagClose.upperBound ..< paramClose.lowerBound].trimmed
            if !key.isEmpty { arguments[key] = value }
            rest = rest[paramClose.upperBound...]
        }
        guard !arguments.isEmpty else { return nil }
        return makeCall(name: name, arguments: arguments)
    }

    static func makeCall(name: String, arguments: [String: String]) -> ToolCall {
        ToolCall(id: callID(), name: name, argumentsJSON: encodeJSON(arguments))
    }

    static func callID() -> String { "call_\(UUID().uuidString.prefix(8))" }

    static func extractToolCallsArray(from text: String) -> [ToolCall] {
        guard
            let start = text.range(of: "<tool_calls>"),
            let end = text.range(of: "</tool_calls>", range: start.upperBound ..< text.endIndex) else { return [] }
        let payload = text[start.upperBound ..< end.lowerBound].trimmed
        guard let rawCalls = decodeJSON([RawArrayCall].self, from: payload) else { return [] }
        return rawCalls.map { ToolCall(id: $0.id ?? callID(), name: $0.name, argumentsJSON: $0.arguments.jsonString) }
    }

    static func parseXML(_ input: String) -> ParsedToolCall? {
        let patterns = [
            ("<tool>", "</tool>"), ("<tool_call>", "</tool_call>"), ("<|function_call|>", "<|/function_call|>")
        ]
        for (open, close) in patterns {
            guard
                let start = input.range(of: open),
                let end = input.range(of: close, range: start.upperBound ..< input.endIndex) else { continue }
            if let json = decodeJSON(ToolCallJSON.self, from: input[start.upperBound ..< end.lowerBound].trimmed) {
                return ParsedToolCall(toolName: json.tool, arguments: json.arguments)
            }
        }
        return nil
    }
}
