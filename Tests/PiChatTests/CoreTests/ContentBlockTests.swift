import Foundation
@testable import PIChat
import Testing

struct MessageContentTests {
    @Test func textContentRoundTrip() throws {
        let original = TextContent(text: "Hello, world!")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(TextContent.self, from: data)
        #expect(original == decoded)
        #expect(decoded.text == "Hello, world!")
    }

    @Test func thinkingContentRoundTrip() throws {
        let original = ThinkingContent(thinking: "thinking...", signature: "sig123")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ThinkingContent.self, from: data)
        #expect(original == decoded)
        #expect(decoded.thinking == "thinking...")
        #expect(decoded.signature == "sig123")
    }

    @Test func thinkingContentWithoutSignatureRoundTrip() throws {
        let original = ThinkingContent(thinking: "thinking...", signature: nil)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ThinkingContent.self, from: data)
        #expect(original == decoded)
        #expect(decoded.signature == nil)
    }

    @Test func toolCallBlockRoundTrip() throws {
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

    @Test func toolCallArgumentsEmpty() {
        let block = ToolCallBlock(id: "c1", name: "test", arguments: [:])
        #expect(block.arguments.isEmpty)
    }

    @Test func imageContentRoundTrip() throws {
        let original = ImageContent(data: "base64data", mimeType: "image/png")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ImageContent.self, from: data)
        #expect(original == decoded)
        #expect(decoded.mimeType == "image/png")
    }

    @Test func contentBlockTextCase() throws {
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

    @Test func contentBlockThinkingCase() throws {
        let block = MessageContent.thinking(ThinkingContent(thinking: "hmm", signature: nil))
        let data = try JSONEncoder().encode(block)
        let decoded = try JSONDecoder().decode(MessageContent.self, from: data)
        #expect(block == decoded)
    }

    @Test func contentBlockToolCallCase() throws {
        let block = MessageContent.toolCall(
            ToolCallBlock(id: "c1", name: "tool", arguments: ["arg": .string("val")])
        )
        let data = try JSONEncoder().encode(block)
        let decoded = try JSONDecoder().decode(MessageContent.self, from: data)
        #expect(block == decoded)
    }

    @Test func contentBlockImageCase() throws {
        let block = MessageContent.image(ImageContent(data: "abc", mimeType: "image/jpeg"))
        let data = try JSONEncoder().encode(block)
        let decoded = try JSONDecoder().decode(MessageContent.self, from: data)
        #expect(block == decoded)
    }
}
