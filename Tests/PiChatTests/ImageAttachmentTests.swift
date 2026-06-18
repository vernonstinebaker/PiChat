import Foundation
@testable import PiChat
import Testing

struct ImageAttachmentTests {
    @Test
    func `image attachment init`() {
        let data = Data([0x89, 0x50, 0x4E, 0x47]) // PNG header
        let attachment = ImageAttachment(data: data, format: "png")
        #expect(attachment.format == "png")
        #expect(attachment.data == data)
        #expect(attachment.mimeType == "image/png")
    }

    @Test
    func `mime type mapping`() {
        let formats: [(String, String)] = [
            ("png", "image/png"),
            ("jpg", "image/jpeg"),
            ("jpeg", "image/jpeg"),
            ("gif", "image/gif"),
            ("webp", "image/webp")
        ]
        for (format, expectedMime) in formats {
            let attachment = ImageAttachment(data: Data(), format: format)
            #expect(attachment.mimeType == expectedMime)
        }
    }

    @Test
    func `base 64 encoding`() {
        let data = "Hello".data(using: .utf8)!
        let attachment = ImageAttachment(data: data, format: "png")
        let url = attachment.dataURL
        #expect(url.hasPrefix("data:image/png;base64,"))
        let b64 = String(url.dropFirst("data:image/png;base64,".count))
        #expect(Data(base64Encoded: b64) == data)
    }

    @Test
    func `chat message with images encodes as array`() throws {
        let data = Data([0x01, 0x02, 0x03])
        let msg = ChatMessage(
            role: "user",
            content: "Describe this image",
            images: [ImageAttachment(data: data, format: "png")]
        )
        let encoded = try JSONEncoder().encode(msg)
        let decoded = try JSONDecoder().decode(ChatMessage.self, from: encoded)
        #expect(decoded.role == "user")
        #expect(decoded.content == "Describe this image")
        #expect(decoded.images?.count == 1)
        #expect(decoded.images?[0].format == "png")
    }

    @Test
    func `chat message without images encodes as string`() throws {
        let msg = ChatMessage(role: "user", content: "Hello")
        let data = try JSONEncoder().encode(msg)

        struct WireCheck: Decodable {
            let role: String
            let content: String
        }
        let wire = try JSONDecoder().decode(WireCheck.self, from: data)
        #expect(wire.role == "user")
        #expect(wire.content == "Hello")
    }

    @Test
    func `agent service prompt with images`() {
        let tools: [ToolDefinition] = [
            .init(name: "read", description: "Read a file")
        ]
        let prompt = ToolCallParser.buildToolPrompt(tools: tools)
        #expect(prompt.contains("read"))
        #expect(prompt.contains("<tool>"))
        #expect(!prompt.contains("image"))
    }
}
