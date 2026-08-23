import Foundation
@testable import PiChat
import Testing

struct StreamEventTests {
    @Test func `finish reason all cases raw values`() {
        #expect(FinishReason.stop.rawValue == "stop")
        #expect(FinishReason.length.rawValue == "length")
        #expect(FinishReason.toolCalls.rawValue == "tool_calls")
        #expect(FinishReason.contentFilter.rawValue == "content_filter")
        #expect(FinishReason.error.rawValue == "error")
        #expect(FinishReason.aborted.rawValue == "aborted")
    }

    @Test func `finish reason codable round trip`() throws {
        let cases: [FinishReason] = [.stop, .length, .toolCalls, .contentFilter, .error, .aborted]
        for reason in cases {
            let data = try JSONEncoder().encode(reason)
            let decoded = try JSONDecoder().decode(FinishReason.self, from: data)
            #expect(reason == decoded)
        }
    }

    @Test func `stream event start`() {
        let event = StreamEvent.start
        #expect(event.description == "start")
    }

    @Test func `stream event text delta`() {
        let event = StreamEvent.textDelta("hello")
        #expect(event.description == "textDelta(\"hello\")")
    }

    @Test func `stream event thinking delta`() {
        let event = StreamEvent.thinkingDelta("thinking")
        #expect(event.description == "thinkingDelta")
    }

    @Test func `stream event tool call start`() {
        let event = StreamEvent.toolCallStart(id: "c1", name: "read")
        #expect(event.description == "toolCallStart(read #c1)")
    }

    @Test func `stream event tool call delta`() {
        let event = StreamEvent.toolCallDelta(delta: "{\"key\"")
        #expect(event.description == "toolCallDelta")
    }

    @Test func `stream event tool call end`() {
        let event = StreamEvent.toolCallEnd
        #expect(event.description == "toolCallEnd")
    }

    @Test func `stream event usage`() {
        let usage = ChatUsage(promptTokens: 10, completionTokens: 20, totalTokens: 30)
        let event = StreamEvent.usage(usage)
        #expect(event.description == "usage(30 tokens)")
    }

    @Test func `stream event done`() {
        let event = StreamEvent.done(finishReason: .stop)
        #expect(event.description == "done(stop)")
    }

    @Test func `stream event error`() {
        let event = StreamEvent.error(ProviderError.invalidURL)
        #expect(event.description.hasPrefix("error("))
        #expect(event.description.hasSuffix(")"))
    }

    @Test func `chat usage equality`() {
        let a = ChatUsage(promptTokens: 10, completionTokens: 20, totalTokens: 30)
        let b = ChatUsage(promptTokens: 10, completionTokens: 20, totalTokens: 30)
        let c = ChatUsage(promptTokens: 1, completionTokens: 2, totalTokens: 3)
        #expect(a == b)
        #expect(a != c)
    }

    @Test func `chat usage round trip`() throws {
        let original = ChatUsage(promptTokens: 100, completionTokens: 50, totalTokens: 150)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ChatUsage.self, from: data)
        #expect(original == decoded)
        #expect(decoded.cachedTokens == 0)
        #expect(decoded.toolSchemaCount == 0)
    }

    @Test func `chat usage round trip includes cache and schema fields`() throws {
        let original = ChatUsage(
            promptTokens: 1000,
            completionTokens: 50,
            totalTokens: 1050,
            cachedTokens: 900,
            toolSchemaCount: 6
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ChatUsage.self, from: data)
        #expect(decoded == original)
        #expect(decoded.cachedTokens == 900)
        #expect(decoded.toolSchemaCount == 6)
    }

    @Test func `chat usage decodes missing cache fields as zero`() throws {
        let json = """
        {"promptTokens":10,"completionTokens":2,"totalTokens":12}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(ChatUsage.self, from: json)
        #expect(decoded.cachedTokens == 0)
        #expect(decoded.toolSchemaCount == 0)
    }
}
