import Foundation
@testable import PiChat
import Testing

struct ChatViewStateTests {
    @Test
    func `image picker adds attachments`() {
        let data = Data([0x01, 0x02, 0x03])
        let attachment = ImageAttachment(data: data, format: "png")
        #expect(attachment.data == data)
        #expect(attachment.format == "png")
        #expect(!attachment.dataURL.isEmpty)
    }
}
