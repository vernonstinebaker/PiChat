import Foundation
@testable import PiChat
import Testing

private func stringArguments(_ call: ToolCall?) -> [String: String] {
    guard
        let call,
        let data = call.argumentsJSON.data(using: .utf8),
        let decoded = try? JSONDecoder().decode([String: String].self, from: data)
    else { return [:] }
    return decoded
}

private func jsonArguments(_ call: ToolCall?) -> [String: JSONValue] {
    guard
        let call,
        let data = call.argumentsJSON.data(using: .utf8),
        let decoded = try? JSONDecoder().decode([String: JSONValue].self, from: data)
    else { return [:] }
    return decoded
}

@Suite("ToolCallParser characterization")
struct ToolCallParserCharacterizationTests {
    // MARK: - Raw JSON object and structured parse

    @Test func `parse decodes raw JSON object with tool key`() {
        let json = #"{"tool":"write","arguments":{"path":"test.swift","content":"hello"}}"#
        let call = ToolCallParser.parse(json)
        #expect(call?.toolName == "write")
        #expect(call?.arguments == ["path": "test.swift", "content": "hello"])
    }

    @Test func `parse decodes raw JSON object with name key fallback`() {
        let json = #"{"name":"read","arguments":{"filePath":"/tmp/a.swift"}}"#
        let call = ToolCallParser.parse(json)
        #expect(call?.toolName == "read")
        #expect(call?.arguments == ["filePath": "/tmp/a.swift"])
    }

    @Test func `parse raw JSON nested escaped arguments`() {
        let json = #"{"tool":"write","arguments":{"content":"line1\nline2 \"quoted\" {braces}","path":"C:\\tmp\\file.swift"}}"#
        let call = ToolCallParser.parse(json)
        #expect(call?.toolName == "write")
        #expect(call?.arguments["content"] == "line1\nline2 \"quoted\" {braces}")
        #expect(call?.arguments["path"] == #"C:\tmp\file.swift"#)
    }

    @Test func `parse raw JSON non-string arguments collapse to empty`() {
        let call = ToolCallParser.parse(#"{"tool":"read","arguments":{"limit":5,"flag":true}}"#)
        #expect(call?.toolName == "read")
        #expect(call?.arguments.isEmpty == true)
    }

    @Test func `parse raw JSON missing arguments defaults to empty`() {
        let call = ToolCallParser.parse(#"{"tool":"read"}"#)
        #expect(call?.toolName == "read")
        #expect(call?.arguments.isEmpty == true)
    }

    @Test func `parse raw JSON missing tool and name returns nil`() {
        #expect(ToolCallParser.parse(#"{"arguments":{"path":"x"}}"#) == nil)
    }

    @Test func `extract ignores untagged raw JSON object`() {
        let text = #"{"name":"read","arguments":{"filePath":"/x"}}"#
        #expect(ToolCallParser.extract(from: text).isEmpty)
    }

    @Test func `parse XML tool tag returns tool call`() {
        let xml = #"<tool>{"name":"read","arguments":{"path":"test.swift"}}</tool>"#
        let call = ToolCallParser.parse(xml)
        #expect(call?.toolName == "read")
        #expect(call?.arguments == ["path": "test.swift"])
    }

    @Test func `parse XML tool_call tag returns tool call`() {
        let xml = #"<tool_call>{"name":"edit","arguments":{"old":"a","new":"b"}}</tool_call>"#
        let call = ToolCallParser.parse(xml)
        #expect(call?.toolName == "edit")
        #expect(call?.arguments == ["old": "a", "new": "b"])
    }

    @Test func `parse XML function_call tag returns tool call`() {
        let xml = #"<|function_call|>{"tool":"read","arguments":{"filePath":"/x"}}<|/function_call|>"#
        let call = ToolCallParser.parse(xml)
        #expect(call?.toolName == "read")
        #expect(call?.arguments == ["filePath": "/x"])
    }

    @Test func `parse XML non-string argument values collapse to empty`() {
        let xml = #"<tool_call>{"name":"read","arguments":{"limit":5}}</tool_call>"#
        let call = ToolCallParser.parse(xml)
        #expect(call?.toolName == "read")
        #expect(call?.arguments.isEmpty == true)
    }

    @Test func `parse XML requires closing tag`() {
        #expect(ToolCallParser.parse(#"<tool>{"name":"read","arguments":{}}"#) == nil)
        #expect(ToolCallParser.parse(#"<tool_call>{"name":"read","arguments":{}}"#) == nil)
    }

    @Test func `parse XML falls through malformed block to next pattern`() {
        let input = #"<tool>{broken}</tool><tool_call>{"name":"read","arguments":{"x":"y"}}</tool_call>"#
        let call = ToolCallParser.parse(input)
        #expect(call?.toolName == "read")
        #expect(call?.arguments == ["x": "y"])
    }

    @Test func `parse plain text and empty input return nil`() {
        #expect(ToolCallParser.parse("plain prose without markup") == nil)
        #expect(ToolCallParser.parse("") == nil)
    }

    // MARK: - JSON array of tool calls (<tool_calls>)

    @Test func `array string arguments preserved verbatim`() {
        let text = #"""
        Working on it.
        <tool_calls>[{"arguments":"{\"command\":\"ls -la\",\"workdir\":\"/tmp\"}","id":"call_1","name":"zsh","type":"function"}]</tool_calls>
        """#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls[0].id == "call_1")
        #expect(calls[0].name == "zsh")
        #expect(calls[0].argumentsJSON == #"{"command":"ls -la","workdir":"/tmp"}"#)
        #expect(ToolCallParser.stripToolCalls(from: text) == "Working on it.")
    }

    @Test func `array object arguments preserve JSON value types`() throws {
        let text = #"""
        <tool_calls>[{"arguments":{"command":"ls -la","limit":3,"ratio":1.5,"flag":true,"nested":{"ok":true},"items":[1,2],"nothing":null},"id":"call_2","name":"zsh"}]</tool_calls>
        """#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        let args = jsonArguments(calls.first)
        #expect(args["command"] == .string("ls -la"))
        #expect(args["limit"] == .int(3))
        #expect(args["ratio"] == .double(1.5))
        #expect(args["flag"] == .bool(true))
        #expect(args["nested"] == .object(["ok": .bool(true)]))
        #expect(args["items"] == .array([.int(1), .int(2)]))
        #expect(args["nothing"] == .null)
    }

    @Test func `array multiple entries preserve order and generate missing id`() {
        let text = #"""
        <tool_calls>[{"arguments":{},"name":"first"},{"arguments":{"k":"v"},"id":"call_7","name":"second"}]</tool_calls>
        """#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 2)
        #expect(calls[0].name == "first")
        #expect(calls[0].id.hasPrefix("call_"))
        #expect(calls[0].id.count == "call_".count + 8)
        #expect(calls[0].argumentsJSON == "{}")
        #expect(calls[1].id == "call_7")
        #expect(calls[1].name == "second")
        #expect(stringArguments(calls[1]) == ["k": "v"])
    }

    @Test func `array malformed payload yields no calls`() {
        let malformed = #"""
        <tool_calls>[{"arguments":{"command":"ls -la"}, {"name":"shell"}]</tool_calls>
        """#
        #expect(ToolCallParser.extract(from: malformed).isEmpty)
        #expect(ToolCallParser.containsToolMarkup(malformed))
    }

    @Test func `array missing required arguments key yields no calls`() {
        let text = #"""
        <tool_calls>[{"id":"call_1","name":"read"}]</tool_calls>
        """#
        #expect(ToolCallParser.extract(from: text).isEmpty)
    }

    @Test func `array only first block is extracted`() {
        let text = #"""
        <tool_calls>[{"arguments":"{}","id":"a","name":"one"}]</tool_calls>
        <tool_calls>[{"arguments":"{}","id":"b","name":"two"}]</tool_calls>
        """#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "one")
    }

    @Test func `array is emitted before tagged calls regardless of position`() {
        let text = #"""
        <tool_call>{"name":"read","arguments":{"a":"1"}}</tool_call>
        <tool_calls>[{"arguments":"{}","id":"arr","name":"from_array"}]</tool_calls>
        """#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.map(\.name) == ["from_array", "read"])
    }

    // MARK: - <tool> JSON body

    @Test func `tool tag parses JSON body with surrounding prose`() {
        let text = #"Before <tool>{"name":"read","arguments":{"filePath":"/tmp/a.swift"}}</tool> after"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "/tmp/a.swift"])
        #expect(ToolCallParser.stripToolCalls(from: text) == "Before  after")
    }

    @Test func `tool tag parses flat filePath and command fields`() {
        let text = #"<tool>{"name":"read","filePath":"/a.swift","command":"cat"}</tool>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "/a.swift", "command": "cat"])
    }

    @Test func `tool tag rejects bare name and function parameter bodies`() {
        let glm = #"<tool>read<arg_key>filePath</arg_key><arg_value>/x</arg_value></tool>"#
        let qwen = #"<tool><function=read><parameter=filePath>/x</parameter></function></tool>"#
        #expect(ToolCallParser.extract(from: glm).isEmpty)
        #expect(ToolCallParser.extract(from: qwen).isEmpty)
    }

    @Test func `tool tag unclosed body parses to end of stream`() {
        let text = #"<tool>{"name":"read","arguments":{"filePath":"/x"}}"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(ToolCallParser.stripToolCalls(from: text) == "")
    }

    // MARK: - <tool_call>{...}</tool_call> JSON body

    @Test func `tool_call JSON single block with prose and stripping`() {
        let text = #"Let me check.<tool_call>{"name":"read","arguments":{"filePath":"/tmp/a.swift"}}</tool_call> Done."#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "/tmp/a.swift"])
        #expect(ToolCallParser.stripToolCalls(from: text) == "Let me check. Done.")
    }

    @Test func `tool_call JSON multiple blocks preserve order`() {
        let text = """
        A<tool_call>{"name":"read","arguments":{"filePath":"/a"}}</tool_call>B<tool_call>\
        {"name":"write","arguments":{"filePath":"/b","content":"hi"}}</tool_call>C
        """
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 2)
        #expect(calls.map(\.name) == ["read", "write"])
        #expect(stringArguments(calls[0]) == ["filePath": "/a"])
        #expect(stringArguments(calls[1]) == ["filePath": "/b", "content": "hi"])
        #expect(ToolCallParser.stripToolCalls(from: text) == "ABC")
    }

    @Test func `tool_call JSON unclosed at end of stream`() {
        let text = #"<tool_call>{"name":"read","arguments":{"filePath":"/x"}}"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "/x"])
        #expect(ToolCallParser.stripToolCalls(from: text) == "")
    }

    @Test func `tool_call JSON flat fields when arguments absent`() {
        let text = #"<tool_call>{"name":"read","filePath":"/tmp/a.txt"}</tool_call>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(stringArguments(calls.first) == ["filePath": "/tmp/a.txt"])
    }

    @Test func `tool_call JSON arguments takes precedence over flat fields`() {
        let text = #"<tool_call>{"name":"read","arguments":{"a":"1"},"filePath":"/ignored","command":"ignored"}</tool_call>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(stringArguments(calls.first) == ["a": "1"])
    }

    @Test func `tool_call JSON typed arguments preserved`() {
        let text = #"""
        <tool_call>{"name":"read","arguments":{"limit":5,"recursive":true,"ratio":1.5,"nested":{"x":1},"list":[1,2],"nothing":null,"text":"hi"}}</tool_call>
        """#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        let args = jsonArguments(calls.first)
        #expect(args["limit"] == .int(5))
        #expect(args["recursive"] == .bool(true))
        #expect(args["ratio"] == .double(1.5))
        #expect(args["nested"] == .object(["x": .int(1)]))
        #expect(args["list"] == .array([.int(1), .int(2)]))
        #expect(args["nothing"] == .null)
        #expect(args["text"] == .string("hi"))
    }

    @Test func `tool_call JSON empty and null arguments yield empty object`() {
        let empty = #"<tool_call>{"name":"read","arguments":{}}</tool_call>"#
        let emptyCalls = ToolCallParser.extract(from: empty)
        #expect(emptyCalls.count == 1)
        #expect(emptyCalls.first?.argumentsJSON == "{}")

        let absent = #"<tool_call>{"name":"read"}</tool_call>"#
        let absentCalls = ToolCallParser.extract(from: absent)
        #expect(absentCalls.count == 1)
        #expect(absentCalls.first?.argumentsJSON == "{}")

        let null = #"<tool_call>{"name":"read","arguments":null}</tool_call>"#
        let nullCalls = ToolCallParser.extract(from: null)
        #expect(nullCalls.count == 1)
        #expect(nullCalls.first?.argumentsJSON == "{}")
    }

    @Test func `tool_call JSON nested and escaped arguments round trip`() {
        let text = #"<tool_call>{"name":"write","arguments":{"content":"line1\nline2 \"quoted\" {braces} [brackets]","path":"C:\\tmp\\file.swift"}}</tool_call>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        let args = stringArguments(calls.first)
        #expect(args["content"] == "line1\nline2 \"quoted\" {braces} [brackets]")
        #expect(args["path"] == #"C:\tmp\file.swift"#)
    }

    @Test func `tool_call malformed JSON body yields no call`() {
        #expect(ToolCallParser.extract(from: #"<tool_call>{not valid json}</tool_call>"#).isEmpty)
        #expect(ToolCallParser.extract(from: #"<tool_call>{"name":"read","arguments":}</tool_call>"#).isEmpty)
        #expect(ToolCallParser.extract(from: #"<tool_call>{"name":</tool_call>"#).isEmpty)
    }

    @Test func `function_call tag supports JSON body`() {
        let text = #"<|function_call|>{"name":"read","arguments":{"filePath":"/x"}}<|/function_call|>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "/x"])
        #expect(ToolCallParser.stripToolCalls(from: text) == "")
    }

    // MARK: - Qwen <function=name><parameter=key> format

    @Test func `qwen closed call extracts name and trimmed parameters`() {
        let text = #"<tool_call><function=write><parameter=filePath>/tmp/a.md</parameter><parameter=content>hello world</parameter></function></tool_call>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "write")
        #expect(stringArguments(calls.first) == ["filePath": "/tmp/a.md", "content": "hello world"])
    }

    @Test func `qwen unclosed tool_call at end of stream parses`() {
        let text = "<tool_call>\n<function=read>\n<parameter=filePath>\nPackage.swift\n</parameter>\n"
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "Package.swift"])
        #expect(ToolCallParser.stripToolCalls(from: text) == "")
    }

    @Test func `qwen whitespace trimmed around function name key and value`() {
        let text = "<tool_call>\n<function= read >\n<parameter= filePath >\n  Package.swift  \n</parameter>\n</function>\n</tool_call>"
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "Package.swift"])
    }

    @Test func `qwen truncated parameter closing tag yields no call`() {
        let truncated = "<tool_call><function=read><parameter=filePath>Package.swift"
        #expect(ToolCallParser.extract(from: truncated).isEmpty)
        let truncatedClose = "<tool_call><function=read><parameter=filePath>Package.swift</parameter"
        #expect(ToolCallParser.extract(from: truncatedClose).isEmpty)
    }

    @Test func `qwen missing parameters yields no call`() {
        let text = #"<tool_call><function=read></function></tool_call>"#
        #expect(ToolCallParser.extract(from: text).isEmpty)
    }

    @Test func `qwen empty parameter value is preserved`() {
        let text = #"<tool_call><function=read><parameter=empty></parameter></function></tool_call>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(stringArguments(calls.first) == ["empty": ""])
    }

    @Test func `qwen rejects empty or malformed function name`() {
        let empty = #"<tool_call><function=><parameter=k>v</parameter></function></tool_call>"#
        #expect(ToolCallParser.extract(from: empty).isEmpty)
        let nestedMarkup = #"<tool_call><function=a<b><parameter=k>v</parameter></function></tool_call>"#
        #expect(ToolCallParser.extract(from: nestedMarkup).isEmpty)
        let missingBracket = #"<tool_call><function=read</tool_call>"#
        #expect(ToolCallParser.extract(from: missingBracket).isEmpty)
    }

    @Test func `qwen multiple sequential blocks extracted`() {
        let text = #"<tool_call><function=read><parameter=filePath>a</parameter></function></tool_call><tool_call><function=read><parameter=filePath>b</parameter></function></tool_call>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 2)
        #expect(calls.map { stringArguments($0)["filePath"] } == ["a", "b"])
    }

    @Test func `qwen markup without wrapper is ignored`() {
        let text = #"<function=read><parameter=filePath>/x</parameter></function>"#
        #expect(ToolCallParser.extract(from: text).isEmpty)
    }

    @Test func `qwen inside function_call tag parses`() {
        let text = #"<|function_call|><function=read><parameter=filePath>/x</parameter></function><|/function_call|>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "/x"])
    }

    // MARK: - GLM <arg_key>/<arg_value> format

    @Test func `glm closed call with prose and stripping`() {
        let text = #"I'll read the file.<tool_call>read<arg_key>filePath</arg_key><arg_value>Package.swift</arg_value></tool_call>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "Package.swift"])
        #expect(ToolCallParser.stripToolCalls(from: text) == "I'll read the file.")
    }

    @Test func `glm unclosed call at end of stream parses`() {
        let text = "Preamble.<tool_call>zsh<arg_key>command</arg_key><arg_value>echo hello</arg_value>"
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "zsh")
        #expect(stringArguments(calls.first) == ["command": "echo hello"])
        #expect(ToolCallParser.stripToolCalls(from: text) == "Preamble.")
    }

    @Test func `glm multiple parameter pairs trim keys but preserve values verbatim`() {
        let text = "<tool_call>write<arg_key> filePath </arg_key><arg_value> /tmp/a.md </arg_value><arg_key>content</arg_key><arg_value>line1\nline2</arg_value></tool_call>"
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "write")
        #expect(stringArguments(calls.first) == ["filePath": " /tmp/a.md ", "content": "line1\nline2"])
    }

    @Test func `glm JSON and quoted string values remain strings`() {
        let text = #"<tool_call>zsh<arg_key>command</arg_key><arg_value>{"a":1,"b":true}</arg_value><arg_key>quoted</arg_key><arg_value>"hello"</arg_value></tool_call>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "zsh")
        let args = stringArguments(calls.first)
        #expect(args["command"] == #"{"a":1,"b":true}"#)
        #expect(args["quoted"] == #""hello""#)
    }

    @Test func `glm empty value accepted`() {
        let text = #"<tool_call>read<arg_key>empty</arg_key><arg_value></arg_value></tool_call>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(stringArguments(calls.first) == ["empty": ""])
    }

    @Test func `glm incomplete pair dropped and incomplete trailing pair stops loop`() {
        let onlyIncomplete = #"<tool_call>write<arg_key>filePath</arg_key><arg_value>/tmp/a</tool_call>"#
        #expect(ToolCallParser.extract(from: onlyIncomplete).isEmpty)

        let trailingIncomplete = #"<tool_call>write<arg_key>a</arg_key><arg_value>1</arg_value><arg_key>b</arg_key><arg_value>2</tool_call>"#
        let calls = ToolCallParser.extract(from: trailingIncomplete)
        #expect(calls.count == 1)
        #expect(stringArguments(calls.first) == ["a": "1"])
    }

    @Test func `glm empty key skipped and empty name rejected`() {
        let emptyKey = #"<tool_call>read<arg_key></arg_key><arg_value>/x</arg_value></tool_call>"#
        #expect(ToolCallParser.extract(from: emptyKey).isEmpty)

        let emptyName = #"<tool_call><arg_key>k</arg_key><arg_value>v</arg_value></tool_call>"#
        #expect(ToolCallParser.extract(from: emptyName).isEmpty)

        let markupName = #"<tool_call>bad<name><arg_key>k</arg_key><arg_value>v</arg_value></tool_call>"#
        #expect(ToolCallParser.extract(from: markupName).isEmpty)
    }

    @Test func `glm inside function_call tag parses`() {
        let text = #"<|function_call|>read<arg_key>filePath</arg_key><arg_value>/x</arg_value><|/function_call|>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "/x"])
    }

    // MARK: - Gemma <|tool_call>call:name{...}<tool_call|>

    @Test func `gemma closed call parses loose pairs`() {
        let text = #"<|tool_call>call:write{filePath:"/tmp/a.md", content:"hello"}<tool_call|>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "write")
        #expect(stringArguments(calls.first) == ["filePath": "/tmp/a.md", "content": "hello"])
        #expect(ToolCallParser.stripToolCalls(from: text) == "")
    }

    @Test func `gemma unclosed call at end of stream parses`() {
        let text = #"<|tool_call>call:read{filePath:"/x"}"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "/x"])
    }

    @Test func `gemma escaped quote tokens normalized`() {
        let text = "<|tool_call>call:read{filePath:<|\"|>Package.swift<|\"|>}<tool_call|>"
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "Package.swift"])
    }

    @Test func `gemma multiple calls extracted in order`() {
        let text = #"<|tool_call>call:read{filePath:"a"}<tool_call|><|tool_call>call:write{filePath:"b"}<tool_call|>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 2)
        #expect(calls.map(\.name) == ["read", "write"])
        #expect(calls.map { stringArguments($0)["filePath"] } == ["a", "b"])
    }

    @Test func `gemma comma inside value splits pairs`() {
        let text = #"<|tool_call>call:write{content:"a, b"}<tool_call|>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(stringArguments(calls.first) == ["content": "a"])
    }

    @Test func `gemma malformed bodies ignored`() {
        let notCall = #"<|tool_call>not a call<tool_call|>"#
        #expect(ToolCallParser.extract(from: notCall).isEmpty)
        let missingBrace = #"<|tool_call>call:read<tool_call|>"#
        #expect(ToolCallParser.extract(from: missingBrace).isEmpty)
        let emptyName = #"<|tool_call>call:{filePath:"x"}<tool_call|>"#
        #expect(ToolCallParser.extract(from: emptyName).isEmpty)
    }

    @Test func `gemma unclosed block stripped from marker to end`() {
        let text = #"Preamble.<|tool_call>call:read{filePath:"x"}"#
        #expect(ToolCallParser.stripToolCalls(from: text) == "Preamble.")
    }

    // MARK: - Muse-Glimmer <atem:invoke> format

    @Test func `atem closed invoke with parameters`() {
        let text = #"<atem:function_calls><atem:invoke name="write"><atem:parameter name="filePath">/tmp/a</atem:parameter><atem:parameter name="content">hello</atem:parameter></atem:invoke></atem:function_calls>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "write")
        #expect(stringArguments(calls.first) == ["filePath": "/tmp/a", "content": "hello"])
        #expect(ToolCallParser.stripToolCalls(from: text) == "")
    }

    @Test func `atem unclosed invoke at end of stream parses`() {
        let text = #"<atem:invoke name="zsh"><atem:parameter name="command">echo hi</atem:parameter>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "zsh")
        #expect(stringArguments(calls.first) == ["command": "echo hi"])
    }

    @Test func `atem truncated mid closing tag cleans value`() {
        let text = #"<atem:function_calls><atem:invoke name="read"><atem:parameter name="a">1</atem:parameter><atem:parameter name="b">2</atem"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(stringArguments(calls.first) == ["a": "1", "b": "2"])
    }

    @Test func `atem empty values and keys dropped`() {
        let text = #"<atem:invoke name="write"><atem:parameter name="filePath">/tmp/a</atem:parameter><atem:parameter name="empty"></atem:parameter><atem:parameter name="">ignored</atem:parameter></atem:invoke>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(stringArguments(calls.first) == ["filePath": "/tmp/a"])
    }

    @Test func `atem multiple invokes collapse into single call`() {
        let text = #"<atem:function_calls><atem:invoke name="read"><atem:parameter name="filePath">a</atem:parameter></atem:invoke><atem:invoke name="read"><atem:parameter name="filePath">b</atem:parameter></atem:invoke></atem:function_calls>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "read")
        #expect(stringArguments(calls.first) == ["filePath": "b"])
    }

    @Test func `atem invoke without parameters still yields call`() {
        let text = #"<atem:invoke name="getTime"></atem:invoke>"#
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.count == 1)
        #expect(calls.first?.name == "getTime")
        #expect(calls.first?.argumentsJSON == "{}")
    }

    @Test func `atem empty name skipped`() {
        let text = #"<atem:invoke name=""><atem:parameter name="k">v</atem:parameter></atem:invoke>"#
        #expect(ToolCallParser.extract(from: text).isEmpty)
    }

    // MARK: - Mixed markup ordering

    @Test func `mixed tag types grouped by pattern order`() {
        let text = """
        <tool>{"name":"from_tool","arguments":{}}</tool>
        <|function_call|>{"name":"from_function","arguments":{}}<|/function_call|>
        <tool_call>{"name":"from_tool_call","arguments":{}}</tool_call>
        """
        let calls = ToolCallParser.extract(from: text)
        #expect(calls.map(\.name) == ["from_tool_call", "from_function", "from_tool"])
    }

    // MARK: - Malformed markup fallback and plain text

    @Test func `plain text has no calls and strips unchanged`() {
        let text = "Plain response with no tool calls at all."
        #expect(ToolCallParser.extract(from: text).isEmpty)
        #expect(ToolCallParser.stripToolCalls(from: text) == text)
        #expect(!ToolCallParser.containsToolMarkup(text))
    }

    @Test func `malformed tool_call prose yields no call and strips block`() {
        let closed = "Before<tool_call>some plain text</tool_call>After"
        #expect(ToolCallParser.containsToolMarkup(closed))
        #expect(ToolCallParser.extract(from: closed).isEmpty)
        #expect(ToolCallParser.stripToolCalls(from: closed) == "BeforeAfter")

        let unclosed = "Before<tool_call>some plain text"
        #expect(ToolCallParser.containsToolMarkup(unclosed))
        #expect(ToolCallParser.extract(from: unclosed).isEmpty)
        #expect(ToolCallParser.stripToolCalls(from: unclosed) == "Before")
    }

    @Test func `strip removes arg_key and arg_value fragments`() {
        let text = "x<arg_key>k</arg_key>y<arg_value>v</arg_value>z"
        #expect(ToolCallParser.stripToolCalls(from: text) == "xyz")
    }

    @Test func `contains markup recognizes each declared marker`() {
        let markers = [
            "<tool_calls>", "</tool_calls>",
            "<tool_call>", "</tool_call>",
            "<|function_call|>", "<|/function_call|>",
            "<tool>", "</tool>",
            "<arg_key>", "</arg_key>",
            "<arg_value>", "</arg_value>"
        ]
        for marker in markers {
            #expect(ToolCallParser.containsToolMarkup(marker), "expected \(marker)")
        }
    }

    @Test func `contains markup ignores gemma and atem markers`() {
        #expect(!ToolCallParser.containsToolMarkup(#"<|tool_call>call:read{filePath:"x"}<tool_call|>"#))
        #expect(!ToolCallParser.containsToolMarkup(#"<atem:invoke name="read"></atem:invoke>"#))
    }

    @Test func `strip removes function_call and tool_calls blocks with prose`() {
        let functionCall = #"A<|function_call|>{"name":"read","arguments":{}}<|/function_call|>B"#
        #expect(ToolCallParser.stripToolCalls(from: functionCall) == "AB")

        let array = #"A<tool_calls>[{"arguments":"{}","name":"read"}]</tool_calls>B"#
        #expect(ToolCallParser.stripToolCalls(from: array) == "AB")
    }

    // MARK: - buildToolPrompt

    @Test func `build prompt empty tools returns empty string`() {
        #expect(ToolCallParser.buildToolPrompt(tools: []) == "")
    }

    @Test func `build prompt lists tools and example`() {
        let tools: [ToolDefinition] = [
            .init(name: "read", description: "Read a file"),
            .init(name: "write", description: "Write a file")
        ]
        let prompt = ToolCallParser.buildToolPrompt(tools: tools)
        #expect(prompt.hasPrefix("\n## Tools\n"))
        #expect(prompt.contains("- read: Read a file\n"))
        #expect(prompt.contains("- write: Write a file\n"))
        #expect(prompt.contains(#"<tool>{"name":"tool_name","arguments":{...}}</tool>"#))
    }
}
