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
    enum Transport {
        case http(URL, headers: [String: String])
        #if os(macOS)
            case stdio(command: String, arguments: [String], environment: [String: String]?)
        #endif
    }

    let transport: Transport
    let session: URLSession
    let httpRequestTimeout: TimeInterval = 15
    private var idCounter = 0
    private var isInitialized = false
    private var cachedTools: [MCPToolInfo] = []
    var httpSessionID: String?

    #if os(macOS)
        var stdioProcess: Process?
        var stdioInput: Pipe?
        var stdioOutput: Pipe?
        var stdioError: Pipe?
        var stdioBuffer = Data()
        var cachedStdioErrorText = ""
        var didDrainStdioError = false
    #endif

    public init(url: URL, headers: [String: String] = [:], session: URLSession = .shared) {
        transport = .http(url, headers: headers)
        self.session = session
    }

    #if os(macOS)
        public init(
            command: String,
            arguments: [String] = [],
            environment: [String: String] = [:],
            session: URLSession = .shared
        ) {
            transport = .stdio(
                command: command,
                arguments: arguments,
                environment: environment.isEmpty ? nil : environment
            )
            self.session = session
        }
    #endif

    deinit {
        #if os(macOS)
            stdioProcess?.terminate()
        #endif
    }

    /// Initializes the MCP connection and returns the server's tool list.
    public func fetchTools() async throws -> [MCPToolInfo] {
        try await ensureInitialized()
        return cachedTools
    }

    /// Calls a named tool with the given arguments and returns the text output.
    public func callTool(name: String, arguments: [String: JSONValue]) async throws -> String {
        try await ensureInitialized()

        let params: JSONValue = .object([
            "name": .string(name),
            "arguments": .object(arguments)
        ])
        let result = try await rpc(method: "tools/call", params: params)
        return textContent(from: result)
    }

    private func ensureInitialized() async throws {
        guard !isInitialized else { return }

        let initParams: JSONValue = .object([
            "protocolVersion": .string("2024-11-05"),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("PiChat"), "version": .string("1.0")])
        ])
        _ = try await rpc(method: "initialize", params: initParams)

        switch transport {
        case .http:
            break
        #if os(macOS)
            case .stdio:
                try sendStdioNotification(method: "notifications/initialized")
        #endif
        }

        let result = try await rpc(method: "tools/list", params: .object([:]))
        guard
            case let .object(obj) = result,
            case let .array(arr) = obj["tools"] else
        {
            cachedTools = []
            isInitialized = true
            return
        }
        cachedTools = arr.compactMap { MCPToolInfo(json: $0) }
        isInitialized = true
    }

    // MARK: Private

    private func nextID() -> Int {
        idCounter += 1
        return idCounter
    }

    private func rpc(method: String, params: JSONValue) async throws -> JSONValue {
        let id = nextID()
        switch transport {
        case let .http(url, headers):
            return try await httpRPC(url: url, headers: headers, method: method, params: params, id: id)
        #if os(macOS)
            case let .stdio(command, arguments, environment):
                if stdioProcess == nil {
                    try startStdioProcess(command: command, arguments: arguments, environment: environment)
                }
                return try sendStdioRPC(method: method, params: params, id: id)
        #endif
        }
    }

    #if os(macOS)
    #endif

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

struct JSONRPCResponse: Decodable {
    let id: Int?
    let result: JSONValue?
    let error: JSONRPCError?
}

struct JSONRPCError: Decodable {
    let code: Int
    let message: String
}

// MARK: - Errors

public enum MCPClientError: LocalizedError, Sendable {
    case invalidResponse
    case httpError(Int)
    case rpcError(Int, String)
    case processError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse: "Invalid MCP server response"
        case let .httpError(code): "MCP HTTP error \(code)"
        case let .rpcError(code, msg): "MCP error \(code): \(msg)"
        case let .processError(message): message
        }
    }
}
