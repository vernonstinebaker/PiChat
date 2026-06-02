import Foundation
@testable import PIChat

/// Simple mock provider that emits a single start + done(.stop) stream.
final class MockProvider: Provider {
    let name: String
    let api: String
    let modelID: String

    init(name: String, api: String, modelID: String) {
        self.name = name
        self.api = api
        self.modelID = modelID
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}

/// Mock provider that immediately throws an API error.
final class ErrorMockProvider: Provider {
    let name = "error"
    let api = "error"
    let modelID = "error"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: ProviderError.apiError("Mock error"))
        }
    }
}
