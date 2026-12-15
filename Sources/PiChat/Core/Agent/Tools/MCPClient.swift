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

// MARK: - Transport State

struct HTTPTransportState {
    let url: URL
    let headers: [String: String]
    var sessionID: String?
}

struct StdioTransportState {
    let command: String
    let arguments: [String]
    let environment: [String: String]
    var process: Process?
    var input: Pipe?
    var output: Pipe?
    var error: Pipe?
    var errorCapture: StdioPipeCapture?
    var outputBuffer = StdioOutputBuffer()
    var pendingResponses: [Int: JSONRPCResponse] = [:]
    var cachedErrorText = ""
    var didDrainError = false
}

enum TransportState {
    case http(HTTPTransportState)
    case stdio(StdioTransportState)
}

// MARK: - MCPClient

/// Lightweight MCP client using Streamable HTTP transport (JSON-RPC over POST).
public actor MCPClient {
    let session: URLSession
    let httpRequestTimeout: TimeInterval = 15
    var idCounter = 0
    var isInitialized = false
    private var cachedTools: [MCPToolInfo] = []
    var transportState: TransportState
    var maxReconnectAttempts = 3
    var reconnectDelay: TimeInterval = 1.0

    public var isProcessTerminated: Bool {
        switch transportState {
        case .http:
            return true
        case let .stdio(state):
            guard let process = state.process else { return true }
            return !process.isRunning
        }
    }

    /// Stops the stdio child process. Used to unblock a hung connection so a
    /// timed-out refresh can move on instead of leaking the process.
    public func terminate() {
        guard case let .stdio(state) = transportState else { return }
        state.error?.fileHandleForReading.readabilityHandler = nil
        state.process?.terminate()
    }

    public func setReconnectDelay(_ delay: TimeInterval) {
        reconnectDelay = delay
    }

    public init(url: URL, headers: [String: String] = [:], session: URLSession = .shared) {
        transportState = .http(
            HTTPTransportState(url: url, headers: headers, sessionID: nil)
        )
        self.session = session
    }

    public init(
        command: String,
        arguments: [String] = [],
        environment: [String: String] = [:],
        session: URLSession = .shared
    ) {
        transportState = .stdio(
            StdioTransportState(
                command: command,
                arguments: arguments,
                environment: environment
            )
        )
        self.session = session
    }

    deinit {
        if case let .stdio(state) = transportState {
            state.error?.fileHandleForReading.readabilityHandler = nil
            state.process?.terminate()
        }
    }

    /// Initializes the MCP connection and returns the server's tool list.
    public func fetchTools() async throws -> [MCPToolInfo] {
        try await ensureInitialized()
        return cachedTools
    }

    /// Calls a named tool with the given arguments and returns the text output.
    public func callTool(name: String, arguments: [String: JSONValue]) async throws -> String {
        try await callToolOutput(name: name, arguments: arguments).content
    }

    /// Calls a named tool with the given arguments and returns structured output.
    public func callToolOutput(name: String, arguments: [String: JSONValue]) async throws -> ToolOutput {
        try await ensureInitialized()

        let params: JSONValue = .object([
            "name": .string(name),
            "arguments": .object(arguments)
        ])
        let result = try await rpc(method: "tools/call", params: params)
        return toolOutput(from: result)
    }

    private func ensureInitialized() async throws {
        guard !isInitialized else { return }

        let initParams: JSONValue = .object([
            "protocolVersion": .string("2024-11-05"),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("PiChat"), "version": .string("1.0")])
        ])
        _ = try await rpc(method: "initialize", params: initParams)

        switch transportState {
        case let .http(state):
            try await httpNotification(
                url: state.url,
                headers: state.headers,
                method: "notifications/initialized"
            )
        case .stdio:
            try sendStdioNotification(method: "notifications/initialized")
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

    private func initializeProcess() async throws {
        let initParams: JSONValue = .object([
            "protocolVersion": .string("2024-11-05"),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("PiChat"), "version": .string("1.0")])
        ])
        let id = nextID()
        _ = try await sendStdioRPC(method: "initialize", params: initParams, id: id)
        try sendStdioNotification(method: "notifications/initialized")
    }

    private func rpc(method: String, params: JSONValue) async throws -> JSONValue {
        switch transportState {
        case let .http(state):
            let id = nextID()
            return try await httpRPC(
                url: state.url,
                headers: state.headers,
                method: method,
                params: params,
                id: id
            )
        case let .stdio(state):
            return try await stdioRPC(state, method: method, params: params)
        }
    }

    private func stdioRPC(
        _ initialState: StdioTransportState,
        method: String,
        params: JSONValue
    ) async throws -> JSONValue {
        var lastError: Error?
        for attempt in 0 ..< maxReconnectAttempts {
            if isProcessTerminated {
                if attempt > 0 {
                    try await Task.sleep(nanoseconds: UInt64(reconnectDelay * 1_000_000_000))
                }
                try restartStdioProcess(
                    command: initialState.command,
                    arguments: initialState.arguments,
                    environment: initialState.environment
                )
                if method != "initialize" {
                    try await initializeProcess()
                }
            }
            // Assign the id after any restart: restartStdioProcess resets
            // the counter, and reusing a live id on one process would
            // cross-wire strictly routed responses.
            let id = nextID()
            do {
                return try await sendStdioRPC(method: method, params: params, id: id)
            } catch {
                lastError = error
                if !isProcessTerminated {
                    throw error
                }
            }
        }
        throw lastError ?? MCPClientError.invalidResponse
    }

    private func toolOutput(from value: JSONValue) -> ToolOutput {
        guard case let .object(obj) = value else {
            return ToolOutput(content: jsonString(value))
        }

        let isError: Bool = if case let .bool(flag) = obj["isError"] {
            flag
        } else {
            false
        }

        guard case let .array(content) = obj["content"] else {
            return ToolOutput(content: jsonString(value), isError: isError)
        }

        let text = content.compactMap { item -> String? in
            guard
                case let .object(o) = item,
                case let .string(text) = o["text"] else { return nil }
            return text
        }.joined(separator: "\n")

        let output = text.isEmpty ? jsonString(value) : text
        return ToolOutput(content: output, isError: isError)
    }

    private func jsonString(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        guard
            let data = try? encoder.encode(value),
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
