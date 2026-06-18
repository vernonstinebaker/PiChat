import Foundation
@testable import PiChat
import Testing

struct MessageContentTests {
    @Test func `text content round trip`() throws {
        let original = TextContent(text: "Hello, world!")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(TextContent.self, from: data)
        #expect(original == decoded)
        #expect(decoded.text == "Hello, world!")
    }

    @Test func `thinking content round trip`() throws {
        let original = ThinkingContent(thinking: "thinking...", signature: "sig123")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ThinkingContent.self, from: data)
        #expect(original == decoded)
        #expect(decoded.thinking == "thinking...")
        #expect(decoded.signature == "sig123")
    }

    @Test func `thinking content without signature round trip`() throws {
        let original = ThinkingContent(thinking: "thinking...", signature: nil)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ThinkingContent.self, from: data)
        #expect(original == decoded)
        #expect(decoded.signature == nil)
    }

    @Test func `tool call block round trip`() throws {
        let original = ToolCallBlock(
            id: "call_123",
            name: "read_file",
            arguments: ["path": .string("/tmp/test.txt")]
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ToolCallBlock.self, from: data)
        #expect(original == decoded)
        #expect(decoded.id == "call_123")
        #expect(decoded.name == "read_file")
    }

    @Test func `tool call arguments empty`() {
        let block = ToolCallBlock(id: "c1", name: "test", arguments: [:])
        #expect(block.arguments.isEmpty)
    }

    @Test func `image content round trip`() throws {
        let original = ImageContent(data: "base64data", mimeType: "image/png")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ImageContent.self, from: data)
        #expect(original == decoded)
        #expect(decoded.mimeType == "image/png")
    }

    @Test func `content block text case`() throws {
        let block = MessageContent.text(TextContent(text: "hello"))
        let data = try JSONEncoder().encode(block)
        let decoded = try JSONDecoder().decode(MessageContent.self, from: data)
        #expect(block == decoded)
        guard case let .text(text) = decoded else {
            Issue.record("Expected .text case")
            return
        }
        #expect(text.text == "hello")
    }

    @Test func `content block thinking case`() throws {
        let block = MessageContent.thinking(ThinkingContent(thinking: "hmm", signature: nil))
        let data = try JSONEncoder().encode(block)
        let decoded = try JSONDecoder().decode(MessageContent.self, from: data)
        #expect(block == decoded)
    }

    @Test func `content block tool call case`() throws {
        let block = MessageContent.toolCall(
            ToolCallBlock(id: "c1", name: "tool", arguments: ["arg": .string("val")])
        )
        let data = try JSONEncoder().encode(block)
        let decoded = try JSONDecoder().decode(MessageContent.self, from: data)
        #expect(block == decoded)
    }

    @Test func `content block image case`() throws {
        let block = MessageContent.image(ImageContent(data: "abc", mimeType: "image/jpeg"))
        let data = try JSONEncoder().encode(block)
        let decoded = try JSONDecoder().decode(MessageContent.self, from: data)
        #expect(block == decoded)
    }
}
