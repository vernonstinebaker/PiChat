import Foundation

// MARK: - Cassette Models

/// Represents a recorded HTTP interaction (request + response pair).
public struct VCRInteraction: Codable, Sendable {
    public let request: VCRRequest
    public let response: VCRResponse

    public init(request: VCRRequest, response: VCRResponse) {
        self.request = request
        self.response = response
    }
}

/// Recorded HTTP request metadata.
public struct VCRRequest: Codable, Sendable {
    public let url: String
    public let method: String
    public let headers: [String: String]
    public let body: Data?

    public init(url: String, method: String, headers: [String: String], body: Data?) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
    }
}

/// Recorded HTTP response metadata.
public struct VCRResponse: Codable, Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String], body: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }
}

/// A cassette file containing multiple recorded HTTP interactions.
public struct VCRCassette: Codable, Sendable {
    public var interactions: [VCRInteraction]

    public init(interactions: [VCRInteraction] = []) {
        self.interactions = interactions
    }

    /// Find the next matching interaction and remove it from the cassette.
    mutating func matchAndConsume(request: URLRequest) -> VCRResponse? {
        guard let url = request.url?.absoluteString else { return nil }
        let method = request.httpMethod ?? "GET"
        let body = request.httpBody

        if let index = interactions.firstIndex(where: {
            $0.request.url == url &&
            $0.request.method == method &&
            $0.request.body == body
        }) {
            let response = interactions[index].response
            interactions.remove(at: index)
            return response
        }
        return nil
    }
}
