import Foundation

struct UITestProvider: Provider {
    let name = "ui-test"
    let api = "mock"
    let modelID: String

    init(modelID: String) {
        self.modelID = modelID
    }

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
