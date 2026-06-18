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
}
