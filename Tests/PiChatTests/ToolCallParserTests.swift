import Foundation
@testable import PiChat
import Testing

@Suite("ToolCallParser structured parsing")
struct ToolCallParserStructuredTests {
    @Test func `parse read tool call from XML`() {
        let xml = "<tool>{\"name\":\"read\",\"arguments\":{\"path\":\"test.swift\"}}</tool>"
        let call = ToolCallParser.parse(xml)
        #expect(call?.toolName == "read")
        #expect(call?.arguments["path"] == "test.swift")
    }

    @Test func `parse write tool call from JSON`() {
        let json = #"{"tool": "write", "arguments": {"path": "test.swift", "content": "hello"}}"#
        let call = ToolCallParser.parse(json)
        #expect(call?.toolName == "write")
        #expect(call?.arguments["path"] == "test.swift")
    }

    @Test func `parse invalid input returns nil`() {
        #expect(ToolCallParser.parse("invalid gibberish") == nil)
    }

    @Test func `parse empty string returns nil`() {
        #expect(ToolCallParser.parse("") == nil)
    }

    @Test func `parse nested arguments`() {
        let json = #"{"tool": "edit", "arguments": {"old_string": "foo", "new_string": "bar"}}"#
        let call = ToolCallParser.parse(json)
        #expect(call?.toolName == "edit")
        #expect(call?.arguments["old_string"] == "foo")
        #expect(call?.arguments["new_string"] == "bar")
    }

    // MARK: - Bare-name arg_key/arg_value format (GLM-4.7 local route, verified 2026-08-16)

    struct ToolCallParserArgKeyFormatTests {
        @Test func `extracts closed bare name call with arg pairs`() {
            let text = "I'll read the file.<tool_call>read<arg_key>filePath</arg_key><arg_value>Package.swift</arg_value></tool_call>"
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 1)
            #expect(calls.first?.name == "read")
            let args = try? JSONDecoder().decode(
                [String: String].self,
                from: Data((calls.first?.argumentsJSON ?? "{}").utf8)
            )
            #expect(args?["filePath"] == "Package.swift")
        }

        @Test func `extracts unclosed bare name call at end of stream`() {
            // GLM-4.7-Flash local route emits this shape with finish_reason=stop
            let text = "Preamble.<tool_call>zsh<arg_key>command</arg_key><arg_value>echo hello</arg_value>"
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 1)
            #expect(calls.first?.name == "zsh")
        }

        @Test func `extracts multiple arg pairs`() {
            let text = #"<tool_call>write<arg_key>filePath</arg_key><arg_value>/tmp/a.md</arg_value><arg_key>content</arg_key><arg_value>hello</arg_value></tool_call>"#
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 1)
            #expect(calls.first?.name == "write")
            let args = try? JSONDecoder().decode(
                [String: String].self,
                from: Data((calls.first?.argumentsJSON ?? "{}").utf8)
            )
            #expect(args?["filePath"] == "/tmp/a.md")
            #expect(args?["content"] == "hello")
        }

        @Test func `extracts unclosed json body at end of stream`() {
            let text = #"<tool_call>{"name":"read","arguments":{"filePath":"/x"}}"#
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 1)
            #expect(calls.first?.name == "read")
        }

        @Test func `preamble survives and markup is stripped`() {
            let text = "Sure, reading now.<tool_call>read<arg_key>filePath</arg_key><arg_value>P.swift</arg_value>"
            let stripped = ToolCallParser.stripToolCalls(from: text)
            #expect(stripped == "Sure, reading now.")
        }

        @Test func `sequential bare calls both extracted`() {
            let text = #"<tool_call>read<arg_key>filePath</arg_key><arg_value>a</arg_value></tool_call> and <tool_call>read<arg_key>filePath</arg_key><arg_value>b</arg_value>"#
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 2)
        }
    }

    // MARK: - function=/parameter= format (Qwen3.8 local route, verified 2026-08-16)

    struct ToolCallParserFunctionNameFormatTests {
        @Test func `extracts unclosed function parameter format`() {
            // Qwen3.8-27B emits this shape with finish_reason=stop
            let text = "<tool_call>\n<function=read>\n<parameter=filePath>\nPackage.swift\n</parameter>\n"
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 1)
            #expect(calls.first?.name == "read")
            let args = try? JSONDecoder().decode(
                [String: String].self,
                from: Data((calls.first?.argumentsJSON ?? "{}").utf8)
            )
            #expect(args?["filePath"] == "Package.swift")
        }

        @Test func `extracts closed function parameter format with multiple params`() {
            let text = #"<tool_call><function=write><parameter=filePath>/tmp/a.md</parameter><parameter=content>hello world</parameter></tool_call>"#
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 1)
            #expect(calls.first?.name == "write")
            let args = try? JSONDecoder().decode(
                [String: String].self,
                from: Data((calls.first?.argumentsJSON ?? "{}").utf8)
            )
            #expect(args?["filePath"] == "/tmp/a.md")
            #expect(args?["content"] == "hello world")
        }

        @Test func `markup stripped from preamble`() {
            let text = "Reading now.<tool_call>\n<function=read>\n<parameter=filePath>\nP.swift\n</parameter>\n"
            let stripped = ToolCallParser.stripToolCalls(from: text)
            #expect(stripped == "Reading now.")
        }
    }

    // MARK: - Gemma <|tool_call|> and Muse-Glimmer <atem:> formats (verified 2026-08-16)

    struct ToolCallParserSpecialTokenFormatsTests {
        @Test func `extracts gemma special token call`() {
            // gemma-4 local route: <|tool_call>call:read{filePath:"Package.swift"}<tool_call|
            let text = #"<|tool_call>call:read{filePath:"Package.swift"}<tool_call|>"#
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 1)
            #expect(calls.first?.name == "read")
            let args = try? JSONDecoder().decode(
                [String: String].self,
                from: Data((calls.first?.argumentsJSON ?? "{}").utf8)
            )
            #expect(args?["filePath"] == "Package.swift")
        }

        @Test func `extracts gemma call without closing token`() {
            let text = #"<|tool_call>call:read{filePath:"/x"}"#
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 1)
            #expect(calls.first?.name == "read")
        }

        @Test func `extracts atem invoke format`() {
            // Muse-Glimmer local route
            let text = #"<atem:function_calls><atem:invoke name="read"><atem:parameter name="filePath">Package.swift</atem:parameter></atem:invoke></atem:function_calls>"#
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 1)
            #expect(calls.first?.name == "read")
            let args = try? JSONDecoder().decode(
                [String: String].self,
                from: Data((calls.first?.argumentsJSON ?? "{}").utf8)
            )
            #expect(args?["filePath"] == "Package.swift")
        }

        @Test func `extracts atem invoke without closing wrapper`() {
            let text = #"<atem:invoke name="zsh"><atem:parameter name="command">echo hi</atem:parameter>"#
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 1)
            #expect(calls.first?.name == "zsh")
        }

        @Test func `strips both formats from text`() {
            let gemma = ToolCallParser
                .stripToolCalls(from: #"...preamble<|tool_call>call:read{filePath:"x"}<tool_call|>"#)
            #expect(gemma == "...preamble")
            let atem = ToolCallParser
                .stripToolCalls(
                    from: #"Preamble.<atem:function_calls><atem:invoke name="read"><atem:parameter name="filePath">x</atem:parameter>"#
                )
            #expect(atem == "Preamble.")
        }
    }

    // MARK: - Truncated atem blocks (Muse-Glimmer cut at max_tokens)

    struct ToolCallParserTruncatedAtemTests {
        @Test func `extracts atem call truncated mid parameter tag`() {
            // Verified wire shape: stream ends inside the closing parameter tag
            let text = #"<atem:function_calls><atem:invoke name="read"><atem:parameter name="filePath">Package.swift</atem"#
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 1)
            #expect(calls.first?.name == "read")
            let args = try? JSONDecoder().decode(
                [String: String].self,
                from: Data((calls.first?.argumentsJSON ?? "{}").utf8)
            )
            #expect(args?["filePath"] == "Package.swift")
        }
    }

    // MARK: - Gemma escaped-quote tokens (real wire format, verified 2026-08-16)

    struct ToolCallParserGemmaQuoteEscapeTests {
        @Test func `strips gemma escaped quote tokens from values`() {
            // Actual wire shape: gemma wraps string values in <|"|> tokens
            let text = "<|tool_call>call:read{filePath:<|\"|>Package.swift<|\"|>}<tool_call|>"
            let calls = ToolCallParser.extract(from: text)
            #expect(calls.count == 1)
            #expect(calls.first?.name == "read")
            let args = try? JSONDecoder().decode(
                [String: String].self,
                from: Data((calls.first?.argumentsJSON ?? "{}").utf8)
            )
            #expect(args?["filePath"] == "Package.swift", "got \(args ?? [:])")
        }
    }
}
