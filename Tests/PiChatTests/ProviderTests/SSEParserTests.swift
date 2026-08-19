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

    @Test func `framer joins multi-line data`() {
        var framer = SSEFramer()
        #expect(framer.ingest(line: "data: {") == nil)
        #expect(framer.ingest(line: "data: \"a\":1") == nil)
        #expect(framer.ingest(line: "data: }") == nil)
        let event = framer.ingest(line: "")
        #expect(event?.data == "{\n\"a\":1\n}")
    }

    @Test func `framer strips crlf`() {
        var framer = SSEFramer()
        #expect(framer.ingest(line: "data: hi\r") == nil)
        let event = framer.ingest(line: "\r")
        #expect(event?.data == "hi")
    }

    @Test func `framer finish flushes trailing event`() {
        var framer = SSEFramer()
        #expect(framer.ingest(line: "data: leftover") == nil)
        #expect(framer.finish()?.data == "leftover")
    }
}
