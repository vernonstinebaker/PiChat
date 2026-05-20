import Foundation

// MARK: - MCPToolInfo

public struct MCPToolInfo: Sendable, Equatable {
    public let name: String
    public let description: String
    public let inputSchema: [String: JSONValue]

    init?(json: JSONValue) {
        guard
            case let .object(obj) = json,
            case let .string(name) = obj["name"] else { return nil }
        self.name = name
        if case let .string(desc) = obj["description"] {
            description = desc
        } else {
            description = ""
        }
        if case let .object(schema) = obj["inputSchema"] {
            inputSchema = schema
        } else {
            inputSchema = [:]
        }
    }

    public init(name: String, description: String, inputSchema: [String: JSONValue] = [:]) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }
}

// MARK: - MCPClient

/// Lightweight MCP client using Streamable HTTP transport (JSON-RPC over POST).
public actor MCPClient {
    private let url: URL
    private let session: URLSession
    private var idCounter = 0

    public init(url: URL, session: URLSession = .shared) {
        self.url = url
        self.session = session
    }

    /// Initializes the MCP connection and returns the server's tool list.
    public func fetchTools() async throws -> [MCPToolInfo] {
        let initParams: JSONValue = .object([
            "protocolVersion": .string("2024-11-05"),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("PiChat"), "version": .string("1.0")])
        ])
        _ = try await rpc(method: "initialize", params: initParams)
        await notify(method: "notifications/initialized")
        let result = try await rpc(method: "tools/list", params: .object([:]))
        guard
            case let .object(obj) = result,
            case let .array(arr) = obj["tools"] else { return [] }
        return arr.compactMap { MCPToolInfo(json: $0) }
    }

    /// Calls a named tool with the given arguments and returns the text output.
    public func callTool(name: String, arguments: [String: JSONValue]) async throws -> String {
        let params: JSONValue = .object([
            "name": .string(name),
            "arguments": .object(arguments)
        ])
        let result = try await rpc(method: "tools/call", params: params)
        return textContent(from: result)
    }

    // MARK: Private

    private func nextID() -> Int {
        idCounter += 1
        return idCounter
    }

    private func rpc(method: String, params: JSONValue) async throws -> JSONValue {
        let id = nextID()
        let body: JSONValue = .object([
            "jsonrpc": .string("2.0"),
            "id": .int(id),
            "method": .string(method),
            "params": params
        ])
        let data = try JSONEncoder().encode(body)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = data
        let (responseData, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MCPClientError.invalidResponse
        }
        guard (200 ... 299).contains(http.statusCode) else {
            throw MCPClientError.httpError(http.statusCode)
        }
        let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
        if contentType.contains("text/event-stream") {
            return try parseSSEResult(from: responseData)
        }
        let decoded = try JSONDecoder().decode(MCPRPCResponse.self, from: responseData)
        if let err = decoded.error {
            throw MCPClientError.rpcError(err.code, err.message)
        }
        return decoded.result ?? .null
    }

    private func notify(method: String) async {
        let body: JSONValue = .object([
            "jsonrpc": .string("2.0"),
            "method": .string(method)
        ])
        guard
            let data = try? JSONEncoder().encode(body),
            var request = Optional(URLRequest(url: url)) else { return }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        _ = try? await session.data(for: request)
    }

    private func parseSSEResult(from data: Data) throws -> JSONValue {
        guard let text = String(data: data, encoding: .utf8) else {
            throw MCPClientError.invalidResponse
        }
        var currentData = ""
        for line in text.components(separatedBy: "\n") {
            if line.isEmpty {
                if
                    let jsonData = currentData.data(using: .utf8),
                    let decoded = try? JSONDecoder().decode(MCPRPCResponse.self, from: jsonData)
                {
                    if let err = decoded.error {
                        throw MCPClientError.rpcError(err.code, err.message)
                    }
                    return decoded.result ?? .null
                }
                currentData = ""
            } else if line.hasPrefix("data: ") {
                currentData += String(line.dropFirst(6))
            }
        }
        throw MCPClientError.invalidResponse
    }

    private func textContent(from value: JSONValue) -> String {
        guard case let .object(obj) = value else { return jsonString(value) }
        guard case let .array(content) = obj["content"] else { return "" }
        return content.compactMap { item -> String? in
            guard
                case let .object(o) = item,
                case let .string(text) = o["text"] else { return nil }
            return text
        }.joined(separator: "\n")
    }

    private func jsonString(_ value: JSONValue) -> String {
        guard
            let data = try? JSONEncoder().encode(value),
            let str = String(data: data, encoding: .utf8) else { return "" }
        return str
    }
}

// MARK: - Wire types

private struct MCPRPCResponse: Decodable {
    let result: JSONValue?
    let error: MCPRPCError?
}

private struct MCPRPCError: Decodable {
    let code: Int
    let message: String
}

// MARK: - Errors

public enum MCPClientError: LocalizedError, Sendable {
    case invalidResponse
    case httpError(Int)
    case rpcError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse: "Invalid MCP server response"
        case let .httpError(code): "MCP HTTP error \(code)"
        case let .rpcError(code, msg): "MCP error \(code): \(msg)"
        }
    }
}
