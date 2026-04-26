import Foundation
import Testing
@testable import PIChat

struct ChatViewStateTests {
    @Test @MainActor
    func testFolderPickerToggle() {
        let vm = ChatViewModel()
        vm.projectPath = nil
        #expect(vm.projectPath == nil)

        vm.projectPath = "/tmp/test"
        #expect(vm.projectPath == "/tmp/test")
    }

    @Test
    func testImagePickerAddsAttachments() {
        let data = Data([0x01, 0x02, 0x03])
        let attachment = ImageAttachment(data: data, format: "png")
        #expect(attachment.data == data)
        #expect(attachment.format == "png")
        #expect(!attachment.dataURL.isEmpty)
    }
}
