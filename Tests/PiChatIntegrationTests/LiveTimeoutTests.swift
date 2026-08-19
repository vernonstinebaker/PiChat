import Foundation
@testable import PiChat
import Testing

struct LiveTimeoutTests {
    @Test func `liveOpenAIProvider local defaults to 600 s request and resource`() throws {
        let provider = try liveOpenAIProvider(
            modelID: "mlx-community/Qwen3.6-27B-4bit",
            endpointKind: .local
        )
        #expect(provider.timeoutInterval == DEFAULT_LOCAL_REQUEST_TIMEOUT)
        #expect(provider.resourceTimeout == DEFAULT_LOCAL_REQUEST_TIMEOUT)
    }
}
