import Foundation
import Testing
@testable import PIChat

@Suite("ToolCallParser structured parsing")
struct ToolCallParserStructuredTests {
    @Test func parseReadToolCallFromXML() {
        let xml = "<tool>{\"name\":\"read\",\"arguments\":{\"path\":\"test.swift\"}}</tool>"
        let call = ToolCallParser.parse(xml)
        #expect(call?.toolName == "read")
        #expect(call?.arguments["path"] == "test.swift")
    }

    @Test func parseWriteToolCallFromJSON() {
        let json = #"{"tool": "write", "arguments": {"path": "test.swift", "content": "hello"}}"#
        let call = ToolCallParser.parse(json)
        #expect(call?.toolName == "write")
        #expect(call?.arguments["path"] == "test.swift")
    }

    @Test func parseInvalidInputReturnsNil() {
        #expect(ToolCallParser.parse("invalid gibberish") == nil)
    }

    @Test func parseEmptyStringReturnsNil() {
        #expect(ToolCallParser.parse("") == nil)
    }

    @Test func parseNestedArguments() {
        let json = #"{"tool": "edit", "arguments": {"old_string": "foo", "new_string": "bar"}}"#
        let call = ToolCallParser.parse(json)
        #expect(call?.toolName == "edit")
        #expect(call?.arguments["old_string"] == "foo")
        #expect(call?.arguments["new_string"] == "bar")
    }
}
