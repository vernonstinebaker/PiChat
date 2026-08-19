import Foundation
import Testing

/// Global state store keyed by a type identifier, so each generic
/// specialization gets its own isolated state.
private final class URLProtocolState {
    var responses: [String: [(HTTPURLResponse, Data)]] = [:]
    var requests: [URLRequest] = []
    var capturedRequestBodies: [String: String] = [:]
    var capturedRequestBodiesList: [String] = []
    var capturedHeaders: [String: [String: String]] = [:]
    let lock = NSLock()
}

private enum StateStorage {
    nonisolated(unsafe) static var states: [ObjectIdentifier: URLProtocolState] = [:]
    nonisolated(unsafe) static var stateLock = NSLock()

    static func `for`<T>(_ type: T.Type) -> URLProtocolState {
        stateLock.withLock {
            let id = ObjectIdentifier(T.self)
            if let state = states[id] {
                return state
            }
            let state = URLProtocolState()
            states[id] = state
            return state
        }
    }
}

/// Generic URLProtocol mock for tests.
///
/// Each test file creates a distinct type via phantom generic parameter:
/// ```
/// typealias MyMock = TestURLProtocol<MyStruct>
/// ```
/// This gives each file its own isolated static state (via `StateStorage`),
/// preventing cross-suite state leakage.
final class TestURLProtocol<T>: URLProtocol, @unchecked Sendable {
    private static var state: URLProtocolState {
        StateStorage.for(T.self)
    }

    /// Enqueue a response to be consumed by a request to `response.url`.
    static func enqueue(_ response: HTTPURLResponse, _ data: Data) {
        let key = response.url?.absoluteString ?? "*"
        state.lock.withLock {
            state.responses[key, default: []].append((response, data))
        }
    }

    /// Convenience: enqueue a 200 JSON response.
    static func enqueueJSON(url: URL, body: String, status: Int = 200) {
        let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        enqueue(response, Data(body.utf8))
    }

    /// Convenience: enqueue a 200 SSE (text/event-stream) response.
    static func enqueueSSE(url: URL, body: String) {
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"]
        )!
        enqueue(response, Data(body.utf8))
    }

    /// Reset all state between tests.
    static func reset() {
        let s = state
        s.lock.withLock {
            s.responses = [:]
            s.requests = []
            s.capturedRequestBodies = [:]
            s.capturedRequestBodiesList = []
            s.capturedHeaders = [:]
        }
    }

    // MARK: - Accessors for assertions

    static var allRequests: [URLRequest] {
        let s = state
        return s.lock.withLock { s.requests }
    }

    static var requests: [URLRequest] {
        let s = state
        return s.lock.withLock { s.requests }
    }

    static var capturedBodies: [String] {
        let s = state
        return s.lock.withLock { s.capturedRequestBodiesList }
    }

    static func capturedRequestBody(for url: URL) -> String? {
        let s = state
        return s.lock.withLock { s.capturedRequestBodies[url.absoluteString] }
    }

    static func capturedHeader(for url: URL) -> [String: String]? {
        let s = state
        return s.lock.withLock { s.capturedHeaders[url.absoluteString] }
    }

    // MARK: - URLProtocol

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let key = request.url?.absoluteString ?? "*"
        let s = Self.state
        s.lock.withLock {
            s.requests.append(request)
            if let bodyString = requestBodyString() {
                s.capturedRequestBodies[key] = bodyString
                s.capturedRequestBodiesList.append(bodyString)
            }
            s.capturedHeaders[key] = request.allHTTPHeaderFields ?? [:]
        }
        let pair: (HTTPURLResponse, Data)? = s.lock.withLock {
            guard var queue = s.responses[key], !queue.isEmpty else { return nil }
            let item = queue.removeFirst()
            s.responses[key] = queue.isEmpty ? nil : queue
            return item
        }
        guard let (response, data) = pair else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    // MARK: - Helpers

    private func requestBodyString() -> String? {
        if let body = request.httpBody {
            return String(data: body, encoding: .utf8)
        }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        var data = Data()
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        guard !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
