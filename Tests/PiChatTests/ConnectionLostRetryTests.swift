import Foundation
@testable import PiChat
import Testing

// MARK: - Connection-lost error reporting (PiChatError)

struct ConnectionLostErrorTests {
    @Test func `connection lost error includes base URL`() throws {
        let baseURL = try #require(URL(string: "http://localhost:5801"))
        let error = URLError(.networkConnectionLost)
        let wrapped = PiChatError.wrapProviderError(error, providerName: "XiaoMi MiMo", baseURL: baseURL)
        let description = wrapped.errorDescription ?? ""
        #expect(description.contains("XiaoMi MiMo"))
        #expect(description.contains("localhost:5801"))
    }

    @Test func `connection lost error without base URL works`() {
        let error = URLError(.networkConnectionLost)
        let wrapped = PiChatError.wrapProviderError(error, providerName: "openai")
        let description = wrapped.errorDescription ?? ""
        #expect(description.contains("openai"))
    }

    @Test func `non connection error still includes base URL`() throws {
        let baseURL = try #require(URL(string: "http://example.com"))
        let error = URLError(.notConnectedToInternet)
        let wrapped = PiChatError.wrapProviderError(error, providerName: "openai", baseURL: baseURL)
        let description = wrapped.errorDescription ?? ""
        #expect(description.contains("openai"))
        #expect(description.contains("example.com"))
    }
}

// MARK: - URLProtocol that fails once then succeeds

private final class FailOnceURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var callCount = 0
    nonisolated(unsafe) static var failCode: URLError.Code = .networkConnectionLost
    nonisolated(unsafe) static var successSSE = "data: {\"id\":\"1\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"m\",\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":\"recovered\"},\"finish_reason\":null}]}\n\ndata: [DONE]\n\n"
    nonisolated(unsafe) static var lock = NSLock()

    static func reset() {
        lock.withLock {
            callCount = 0
            failCode = .networkConnectionLost
            successSSE = "data: {\"id\":\"1\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"m\",\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":\"recovered\"},\"finish_reason\":null}]}\n\ndata: [DONE]\n\n"
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let attempt: Int = Self.lock.withLock {
            Self.callCount += 1
            return Self.callCount
        }
        if attempt == 1 {
            client?.urlProtocol(self, didFailWithError: URLError(Self.failCode))
        } else {
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Self.successSSE.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

private struct FailOncePhantom {}

// MARK: - Retry on network connection lost

@Suite(.serialized) struct ConnectionLostRetryTests {
    @Test func `retries once on connection lost`() async throws {
        FailOnceURLProtocol.reset()
        FailOnceURLProtocol.failCode = .networkConnectionLost

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FailOnceURLProtocol.self]
        let baseURL = try #require(URL(string: "http://test.local"))
        let provider = OpenAIProvider(
            name: "test-provider",
            modelID: "test-model",
            baseURL: baseURL,
            sessionConfiguration: config
        )

        var receivedText = ""
        for try await event in provider.stream(model: "test-model", messages: [], tools: [], options: StreamOptions()) {
            if case let .textDelta(text) = event {
                receivedText += text
            }
        }

        #expect(FailOnceURLProtocol.callCount == 2, "Should have retried exactly once")
        #expect(receivedText == "recovered", "Should have received the second response")
    }

    @Test func `retries on timeout error`() async throws {
        FailOnceURLProtocol.reset()
        FailOnceURLProtocol.failCode = .timedOut

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FailOnceURLProtocol.self]
        let baseURL = try #require(URL(string: "http://test.local"))
        let provider = OpenAIProvider(
            name: "test-provider",
            modelID: "test-model",
            baseURL: baseURL,
            sessionConfiguration: config,
            retryPolicy: RetryPolicy(maxAttempts: 3, baseDelay: 0.01, maxDelay: 0.02)
        )

        var receivedText = ""
        for try await event in provider.stream(model: "test-model", messages: [], tools: [], options: StreamOptions()) {
            if case let .textDelta(text) = event {
                receivedText += text
            }
        }

        #expect(FailOnceURLProtocol.callCount == 2, "Should have retried the timeout")
        #expect(receivedText == "recovered")
    }

    @Test func `does not retry on not-connected-to-internet`() async throws {
        FailOnceURLProtocol.reset()
        FailOnceURLProtocol.failCode = .notConnectedToInternet

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FailOnceURLProtocol.self]
        let baseURL = try #require(URL(string: "http://test.local"))
        let provider = OpenAIProvider(
            name: "test-provider",
            modelID: "test-model",
            baseURL: baseURL,
            sessionConfiguration: config,
            retryPolicy: RetryPolicy(maxAttempts: 3, baseDelay: 0.01, maxDelay: 0.02)
        )

        do {
            for try await _ in provider
                .stream(model: "test-model", messages: [], tools: [], options: StreamOptions()) {}
            Issue.record("Expected error to be thrown")
        } catch {
            // expected
        }

        #expect(FailOnceURLProtocol.callCount == 1, "Should not retry on non-transient network errors")
    }
}
