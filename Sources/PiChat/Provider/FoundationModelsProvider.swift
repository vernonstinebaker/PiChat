import Foundation
#if canImport(FoundationModels)
    import FoundationModels
#endif

/// Optional provider that wraps Apple's Foundation Models API (on-device LLM).
/// Only available on macOS 26+ with compatible hardware.
public struct FoundationModelsProvider: Provider {
    public let name = "apple-foundation"
    public let modelID = "apple-foundation-model"

    /// Runtime availability check.
    public static var isAvailable: Bool {
        #if canImport(FoundationModels)
            if #available(macOS 26.0, *) {
                return SystemLanguageModel().isAvailable
            }
            return false
        #else
            return false
        #endif
    }

    public func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            #if canImport(FoundationModels)
                guard #available(macOS 26.0, *) else {
                    continuation.finish(throwing: ProviderError.apiError("Foundation Models requires macOS 26"))
                    return
                }
                let task = Task {
                    let session = LanguageModelSession()
                    let prompt = messages.map(\.contentText).joined(separator: "\n")
                    let stream = session.streamResponse(to: prompt)
                    for try await partial in stream {
                        let text = partial.content
                        continuation.yield(.textDelta(text))
                    }
                    continuation.yield(.done(finishReason: .stop))
                    continuation.finish()
                }
                continuation.onTermination = { _ in
                    task.cancel()
                }
            #else
                continuation.finish(throwing: ProviderError.apiError("Foundation Models not available"))
            #endif
        }
    }
}
