import Foundation
@testable import PiChat
import Testing

// MARK: - Scripted URLProtocol for retry integration tests

enum RetryTestResponse {
    case httpStatus(Int, headers: [String: String])
    case urlError(URLError.Code)
    case success(sse: String)
    /// 200 header + partial SSE bytes, then the connection drops mid-stream.
    case successThenDrop(sse: String)
}

private final class ScriptedRetryURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var script: [RetryTestResponse] = []
    nonisolated(unsafe) static var callCount = 0
    nonisolated(unsafe) static var lock = NSLock()

    static func reset(_ script: [RetryTestResponse]) {
        lock.withLock {
            Self.script = script
            callCount = 0
        }
    }

    static func currentCallCount() -> Int {
        lock.withLock { callCount }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let attempt = Self.lock.withLock {
            Self.callCount += 1
            return Self.callCount
        }
        let response = Self.lock.withLock {
            Self.script[min(attempt - 1, Self.script.count - 1)]
        }
        switch response {
        case let .urlError(code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case let .httpStatus(status, headers):
            let http = HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )!
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"error": "try again"}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case let .success(sse):
            let http = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(sse.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case let .successThenDrop(sse):
            let http = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(sse.utf8))
            client?.urlProtocol(
                self,
                didFailWithError: URLError(.networkConnectionLost)
            )
        }
    }

    override func stopLoading() {}
}

// MARK: - HTTP status retry behavior

@Suite(.serialized) struct ProviderRetryTests {
    private static let successSSE = "data: {\"id\":\"1\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"m\",\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":\"recovered\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"

    private func makeProvider() throws -> OpenAIProvider {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ScriptedRetryURLProtocol.self]
        return try OpenAIProvider(
            name: "retry-test",
            modelID: "test-model",
            baseURL: #require(URL(string: "http://retry.local")),
            sessionConfiguration: config,
            retryPolicy: RetryPolicy(maxAttempts: 3, baseDelay: 0.01, maxDelay: 0.02)
        )
    }

    @Test func `retries 429 then succeeds`() async throws {
        ScriptedRetryURLProtocol.reset([
            .httpStatus(429, headers: ["Retry-After": "0"]),
            .success(sse: Self.successSSE)
        ])
        let provider = try makeProvider()

        var receivedText = ""
        for try await event in provider.stream(
            model: "test-model", messages: [], tools: [], options: StreamOptions()
        ) {
            if case let .textDelta(text) = event {
                receivedText += text
            }
        }

        #expect(ScriptedRetryURLProtocol.currentCallCount() == 2)
        #expect(receivedText == "recovered")
    }

    @Test func `retries 503 until exhausted then throws`() async throws {
        ScriptedRetryURLProtocol.reset([
            .httpStatus(503, headers: [:])
        ])
        let provider = try makeProvider()

        var thrown: Error?
        do {
            for try await _ in provider.stream(
                model: "test-model", messages: [], tools: [], options: StreamOptions()
            ) {}
        } catch {
            thrown = error
        }

        #expect(ScriptedRetryURLProtocol.currentCallCount() == 3)
        let httpError = try #require(thrown as? ProviderError)
        if case let .httpError(statusCode, _, _) = httpError {
            #expect(statusCode == 503)
        } else {
            Issue.record("Expected httpError, got \(httpError)")
        }
    }

    @Test func `does not retry 401`() async throws {
        ScriptedRetryURLProtocol.reset([
            .httpStatus(401, headers: [:])
        ])
        let provider = try makeProvider()

        var thrown: Error?
        do {
            for try await _ in provider.stream(
                model: "test-model", messages: [], tools: [], options: StreamOptions()
            ) {}
        } catch {
            thrown = error
        }

        #expect(ScriptedRetryURLProtocol.currentCallCount() == 1)
        #expect(thrown != nil)
    }

    @Test func `retries connection refused then succeeds`() async throws {
        ScriptedRetryURLProtocol.reset([
            .urlError(.cannotConnectToHost),
            .success(sse: Self.successSSE)
        ])
        let provider = try makeProvider()

        var receivedText = ""
        for try await event in provider.stream(
            model: "test-model", messages: [], tools: [], options: StreamOptions()
        ) {
            if case let .textDelta(text) = event {
                receivedText += text
            }
        }

        #expect(ScriptedRetryURLProtocol.currentCallCount() == 2)
        #expect(receivedText == "recovered")
    }

    @Test func `terminal connection failure names the endpoint`() async throws {
        ScriptedRetryURLProtocol.reset([
            .urlError(.cannotConnectToHost)
        ])
        let provider = try makeProvider()

        var thrown: Error?
        do {
            for try await _ in provider.stream(
                model: "test-model", messages: [], tools: [], options: StreamOptions()
            ) {}
        } catch {
            thrown = error
        }

        let message = thrown?.localizedDescription ?? ""
        #expect(message.contains("retry.local"), "endpoint must appear in connection error, got: \(message)")
    }

    @Test func `mid-stream failure is not retried at provider level`() async throws {
        let partialSSE = "data: {\"id\":\"1\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"m\",\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":\"partial\"},\"finish_reason\":null}]}\n\n"
        ScriptedRetryURLProtocol.reset([
            .successThenDrop(sse: partialSSE)
        ])
        let provider = try makeProvider()

        var thrown: Error?
        do {
            for try await _ in provider.stream(
                model: "test-model", messages: [], tools: [], options: StreamOptions()
            ) {}
        } catch {
            thrown = error
        }

        // Provider retries only cover connection establishment; once bytes
        // have flowed, failures surface to the agent loop for resume.
        #expect(ScriptedRetryURLProtocol.currentCallCount() == 1)
        #expect(thrown != nil)
    }
}
