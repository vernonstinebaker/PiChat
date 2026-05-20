import Foundation
@testable import PIChat
import Testing

struct ChatViewStateTests {
    @Test
    func imagePickerAddsAttachments() {
        let data = Data([0x01, 0x02, 0x03])
        let attachment = ImageAttachment(data: data, format: "png")
        #expect(attachment.data == data)
        #expect(attachment.format == "png")
        #expect(!attachment.dataURL.isEmpty)
    }
}
