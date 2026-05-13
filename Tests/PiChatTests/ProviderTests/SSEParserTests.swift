import Foundation
@testable import PIChat
import Testing

struct SSEParserTests {
    @Test func parseSimpleSSE() async throws {
        let input = "data: Hello\n\ndata: World\n\n"
        let stream = try SSESession.stream(from: #require(input.data(using: .utf8)))
        var events: [SSEEvent] = []
        for try await event in stream {
            events.append(event)
        }
        #expect(events.count == 2)
        if events.count >= 2 {
            #expect(events[0].data == "Hello")
            #expect(events[1].data == "World")
        }
    }

    @Test func parseSSEWithDoneSentinel() async throws {
        let input = "data: Hello\n\ndata: [DONE]\n\n"
        let stream = try SSESession.stream(from: #require(input.data(using: .utf8)))
        var events: [SSEEvent] = []
        for try await event in stream {
            events.append(event)
        }
        #expect(events.count == 2)
        if events.count >= 2 {
            #expect(events[0].data == "Hello")
            #expect(events[1].data == "[DONE]")
        }
    }

    @Test func parseSSEMultipleLines() async throws {
        let input = "data: {\"key\": \"value\"}\n\n"
        let stream = try SSESession.stream(from: #require(input.data(using: .utf8)))
        var events: [SSEEvent] = []
        for try await event in stream {
            events.append(event)
        }
        #expect(events.count == 1)
        if events.count >= 1 {
            #expect(events[0].data == "{\"key\": \"value\"}")
        }
    }

    @Test func parseSSEEventField() async throws {
        let input = "event: done\ndata: {\"status\": \"ok\"}\n\n"
        let stream = try SSESession.stream(from: #require(input.data(using: .utf8)))
        var events: [SSEEvent] = []
        for try await event in stream {
            events.append(event)
        }
        #expect(events.count == 1)
        if events.count >= 1 {
            #expect(events[0].event == "done")
            #expect(events[0].data == "{\"status\": \"ok\"}")
        }
    }
}
