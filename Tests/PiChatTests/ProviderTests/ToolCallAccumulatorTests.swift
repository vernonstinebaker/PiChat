import Foundation
@testable import PiChat
import Testing

struct ToolCallAccumulatorTests {
    @Test func `id then index-only deltas merge`() throws {
        var accumulator = ToolCallAccumulator()
        let first = try JSONDecoder().decode(
            ToolCallDelta.self,
            from: Data(#"{"id":"call_1","function":{"name":"read","arguments":""}}"#.utf8)
        )
        let second = try JSONDecoder().decode(
            ToolCallDelta.self,
            from: Data(#"{"index":0,"function":{"arguments":"{\"filePath\":\"a.swift\"}"}}"#.utf8)
        )
        accumulator.update(from: first)
        accumulator.update(from: second)
        let calls = accumulator.finalize()
        #expect(calls.count == 1)
        #expect(calls[0].id == "call_1")
        #expect(calls[0].name == "read")
        #expect(calls[0].argumentsJSON.contains("filePath"))
    }

    @Test func `finalize skips empty name`() {
        var accumulator = ToolCallAccumulator()
        accumulator.update(from: ToolCallDelta(
            id: nil,
            index: 0,
            function: ToolCallFunctionDelta(name: nil, arguments: "{")
        ))
        #expect(accumulator.finalize().isEmpty)
    }
}
