import Foundation
@testable import PIChat
import Testing

struct StreamEventTests {
    @Test func finishReasonAllCasesRawValues() {
        #expect(FinishReason.stop.rawValue == "stop")
        #expect(FinishReason.length.rawValue == "length")
        #expect(FinishReason.toolCalls.rawValue == "tool_calls")
        #expect(FinishReason.contentFilter.rawValue == "content_filter")
        #expect(FinishReason.error.rawValue == "error")
        #expect(FinishReason.aborted.rawValue == "aborted")
    }

    @Test func finishReasonCodableRoundTrip() throws {
        let cases: [FinishReason] = [.stop, .length, .toolCalls, .contentFilter, .error, .aborted]
        for reason in cases {
            let data = try JSONEncoder().encode(reason)
            let decoded = try JSONDecoder().decode(FinishReason.self, from: data)
            #expect(reason == decoded)
        }
    }

    @Test func streamEventStart() {
        let event = StreamEvent.start
        #expect(event.description == "start")
    }

    @Test func streamEventTextDelta() {
        let event = StreamEvent.textDelta("hello")
        #expect(event.description == "textDelta(\"hello\")")
    }

    @Test func streamEventThinkingDelta() {
        let event = StreamEvent.thinkingDelta("thinking")
        #expect(event.description == "thinkingDelta")
    }

    @Test func streamEventToolCallStart() {
        let event = StreamEvent.toolCallStart(index: 0, id: "c1", name: "read")
        #expect(event.description == "toolCallStart(read #c1)")
    }

    @Test func streamEventToolCallDelta() {
        let event = StreamEvent.toolCallDelta(index: 0, delta: "{\"key\"")
        #expect(event.description == "toolCallDelta")
    }

    @Test func streamEventToolCallEnd() {
        let event = StreamEvent.toolCallEnd(index: 0)
        #expect(event.description == "toolCallEnd")
    }

    @Test func streamEventUsage() {
        let usage = ChatUsage(promptTokens: 10, completionTokens: 20, totalTokens: 30)
        let event = StreamEvent.usage(usage)
        #expect(event.description == "usage(30 tokens)")
    }

    @Test func streamEventDone() {
        let event = StreamEvent.done(finishReason: .stop)
        #expect(event.description == "done(stop)")
    }

    @Test func streamEventError() {
        let event = StreamEvent.error(ProviderError.invalidURL)
        #expect(event.description.hasPrefix("error("))
        #expect(event.description.hasSuffix(")"))
    }

    @Test func chatUsageEquality() {
        let a = ChatUsage(promptTokens: 10, completionTokens: 20, totalTokens: 30)
        let b = ChatUsage(promptTokens: 10, completionTokens: 20, totalTokens: 30)
        let c = ChatUsage(promptTokens: 1, completionTokens: 2, totalTokens: 3)
        #expect(a == b)
        #expect(a != c)
    }

    @Test func chatUsageRoundTrip() throws {
        let original = ChatUsage(promptTokens: 100, completionTokens: 50, totalTokens: 150)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ChatUsage.self, from: data)
        #expect(original == decoded)
    }
}
