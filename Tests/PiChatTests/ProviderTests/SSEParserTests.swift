import Foundation
@testable import PiChat
import Testing

struct SSEParserTests {
    @Test func `parse simple SSE`() async throws {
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

    @Test func `parse SSE with done sentinel`() async throws {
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

    @Test func `parse SSE multiple lines`() async throws {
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

    @Test func `parse SSE event field`() async throws {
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
