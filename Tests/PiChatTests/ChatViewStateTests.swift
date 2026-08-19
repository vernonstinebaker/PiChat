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

    @Test func `frozen messages drop the in-flight assistant`() {
        let streamingID = UUID()
        let user = Message(role: .user, content: [.text(TextContent(text: "hi"))])
        let assistant = Message(id: streamingID, role: .assistant, content: [.text(TextContent(text: "hel"))])
        let frozen = ChatTranscriptLayout.frozenMessages(
            [user, assistant],
            isStreaming: true,
            streamingID: streamingID
        )
        #expect(frozen.count == 1)
        #expect(frozen[0].role == .user)
    }

    @Test func `frozen runs skip live assistant until stream ends`() {
        let streamingID = UUID()
        let user = Message(role: .user, content: [.text(TextContent(text: "hi"))])
        let assistant = Message(id: streamingID, role: .assistant, content: [.text(TextContent(text: "hel"))])
        let live = ChatTranscriptLayout.frozenTimelineRuns(
            messages: [user, assistant],
            isStreaming: true,
            streamingID: streamingID
        )
        #expect(live.allSatisfy { run in
            !run.entries.contains { entry in
                if case let .assistant(_, content, _) = entry {
                    return content == "hel"
                }
                return false
            }
        })
        let done = ChatTranscriptLayout.frozenTimelineRuns(
            messages: [user, assistant],
            isStreaming: false,
            streamingID: streamingID
        )
        #expect(!done.isEmpty)
    }

    @Test func `refresh only when count or streaming changes`() {
        #expect(
            ChatTranscriptLayout.shouldRefreshFrozenRuns(
                previousCount: 2, count: 2, wasStreaming: true, isStreaming: true
            ) == false
        )
        #expect(
            ChatTranscriptLayout.shouldRefreshFrozenRuns(
                previousCount: 2, count: 3, wasStreaming: true, isStreaming: true
            )
        )
        #expect(
            ChatTranscriptLayout.shouldRefreshFrozenRuns(
                previousCount: 3, count: 3, wasStreaming: true, isStreaming: false
            )
        )
    }

    @Test func `live markdown is plain while streaming`() {
        #expect(LiveMarkdownMode.mode(isLive: true) == .plain)
        #expect(LiveMarkdownMode.mode(isLive: false) == .markdown)
    }
}
