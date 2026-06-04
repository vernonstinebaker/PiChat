import Foundation

struct UITestProvider: Provider {
    let name = "ui-test"
    let modelID: String

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options _: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.textDelta("UI test "))
            continuation.yield(.textDelta("response"))
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}
