import Foundation

// MARK: - VCR Mode

public enum VCRMode: Sendable {
    /// Record all HTTP interactions to the cassette file.
    case record
    /// Replay interactions from the cassette file; fail if no match found.
    case playback
    /// Pass through to the network without recording or playback.
    case passthrough
}

// MARK: - VCR URL Protocol

/// A URLProtocol that records or replays HTTP interactions for deterministic testing.
// NOTE: URLProtocol is not Sendable; we use nonisolated(unsafe) for the static
// mutable state because VCR is test-only infrastructure with explicit configure/reset.
public final class VCRProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var mode: VCRMode = .passthrough
    nonisolated(unsafe) private static var cassetteURL: URL?
    nonisolated(unsafe) private static var cassette: VCRCassette?

    private var dataTask: URLSessionDataTask?

    // MARK: - Configuration

    /// Configure the VCR system with a mode and cassette file path.
    public static func configure(mode: VCRMode, cassetteURL: URL) {
        lock.lock()
        defer { lock.unlock() }
        Self.mode = mode
        Self.cassetteURL = cassetteURL

        switch mode {
        case .playback:
            // Load existing cassette
            if let data = try? Data(contentsOf: cassetteURL) {
                Self.cassette = try? JSONDecoder().decode(VCRCassette.self, from: data)
            } else {
                Self.cassette = VCRCassette()
            }
        case .record:
            // Start with empty cassette or load existing to append
            if let data = try? Data(contentsOf: cassetteURL) {
                Self.cassette = (try? JSONDecoder().decode(VCRCassette.self, from: data)) ?? VCRCassette()
            } else {
                Self.cassette = VCRCassette()
            }
        case .passthrough:
            Self.cassette = nil
        }
    }

    /// Reset VCR to passthrough mode and clear state.
    public static func reset() {
        lock.lock()
        defer { lock.unlock() }
        mode = .passthrough
        cassetteURL = nil
        cassette = nil
    }

    // MARK: - URLProtocol Overrides

    public override class func canInit(with request: URLRequest) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard mode != .passthrough else { return false }
        guard request.url?.scheme?.hasPrefix("http") == true else { return false }
        return true
    }

    public override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    public override func startLoading() {
        VCRProtocol.lock.lock()
        let currentMode = VCRProtocol.mode
        VCRProtocol.lock.unlock()

        switch currentMode {
        case .record:
            performAndRecord()
        case .playback:
            playback()
        case .passthrough:
            // Should not reach here due to canInit, but handle gracefully
            performPassthrough()
        }
    }

    public override func stopLoading() {
        dataTask?.cancel()
        dataTask = nil
    }

    // MARK: - Recording

    private func performAndRecord() {
        // Create a new session WITHOUT VCRProtocol to avoid recursion
        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config)
        let currentRequest = request
        let clientRef = client

        dataTask = session.dataTask(with: request) { data, response, error in
            if let error {
                clientRef?.urlProtocol(self, didFailWithError: error)
                return
            }

            guard let httpResponse = response as? HTTPURLResponse, let data else {
                let err = NSError(domain: "VCR", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid response"])
                clientRef?.urlProtocol(self, didFailWithError: err)
                return
            }

            // Record the interaction
            self.recordInteraction(request: currentRequest, response: httpResponse, body: data)

            // Forward the response
            clientRef?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
            clientRef?.urlProtocol(self, didLoad: data)
            clientRef?.urlProtocolDidFinishLoading(self)
        }
        dataTask?.resume()
    }

    private func recordInteraction(request: URLRequest, response: HTTPURLResponse, body: Data) {
        VCRProtocol.lock.lock()
        defer { VCRProtocol.lock.unlock() }

        let vcrRequest = VCRRequest(
            url: request.url?.absoluteString ?? "",
            method: request.httpMethod ?? "GET",
            headers: request.allHTTPHeaderFields ?? [:],
            body: request.httpBody
        )
        let vcrResponse = VCRResponse(
            statusCode: response.statusCode,
            headers: (response.allHeaderFields as? [String: String]) ?? [:],
            body: body
        )
        let interaction = VCRInteraction(request: vcrRequest, response: vcrResponse)
        VCRProtocol.cassette?.interactions.append(interaction)

        // Persist immediately
        if let url = VCRProtocol.cassetteURL, let cassette = VCRProtocol.cassette {
            if let data = try? JSONEncoder().encode(cassette) {
                try? data.write(to: url)
            }
        }
    }

    // MARK: - Playback

    private func playback() {
        VCRProtocol.lock.lock()
        let response = VCRProtocol.cassette?.matchAndConsume(request: request)
        VCRProtocol.lock.unlock()

        guard let response else {
            let error = NSError(
                domain: "VCR",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "No cassette match for \(request.url?.absoluteString ?? "unknown")"]
            )
            client?.urlProtocol(self, didFailWithError: error)
            return
        }

        guard let url = request.url else {
            let error = NSError(domain: "VCR", code: -3, userInfo: [NSLocalizedDescriptionKey: "Missing URL"])
            client?.urlProtocol(self, didFailWithError: error)
            return
        }

        let httpResponse = HTTPURLResponse(
            url: url,
            statusCode: response.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: response.headers
        )!

        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    // MARK: - Passthrough (fallback)

    private func performPassthrough() {
        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config)
        let clientRef = client

        dataTask = session.dataTask(with: request) { data, response, error in
            if let error {
                clientRef?.urlProtocol(self, didFailWithError: error)
                return
            }
            if let response {
                clientRef?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            if let data {
                clientRef?.urlProtocol(self, didLoad: data)
            }
            clientRef?.urlProtocolDidFinishLoading(self)
        }
        dataTask?.resume()
    }
}
