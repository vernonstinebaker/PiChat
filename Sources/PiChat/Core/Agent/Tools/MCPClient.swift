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
        case stdio(command: String, arguments: [String], environment: [String: String]?)
    }

    let transport: Transport
    let session: URLSession
    let httpRequestTimeout: TimeInterval = 15
    var idCounter = 0
    var isInitialized = false
    private var cachedTools: [MCPToolInfo] = []
    var httpSessionID: String?

    var stdioProcess: Process?
    var stdioInput: Pipe?
    var stdioOutput: Pipe?
    var stdioError: Pipe?
    var stdioErrorCapture: StdioPipeCapture?
    var stdioOutputBuffer = StdioOutputBuffer()
    /// Responses decoded off the wire but not yet claimed by their request.
    /// Concurrent calls against one server interleave on the shared stdio
    /// pipe, so replies must be routed by request id, not arrival order.
    var pendingStdioResponses: [Int: JSONRPCResponse] = [:]
    var cachedStdioErrorText = ""
    var didDrainStdioError = false
    var maxReconnectAttempts = 3
    var reconnectDelay: TimeInterval = 1.0

    public var isProcessTerminated: Bool {
        guard let process = stdioProcess else { return true }
        return !process.isRunning
    }

    /// Stops the stdio child process. Used to unblock a hung connection so a
    /// timed-out refresh can move on instead of leaking the process.
    public func terminate() {
        stdioError?.fileHandleForReading.readabilityHandler = nil
        stdioProcess?.terminate()
    }

    public func setReconnectDelay(_ delay: TimeInterval) {
        reconnectDelay = delay
    }

    public init(url: URL, headers: [String: String] = [:], session: URLSession = .shared) {
        transport = .http(url, headers: headers)
        self.session = session
    }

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

    deinit {
        stdioError?.fileHandleForReading.readabilityHandler = nil
        stdioProcess?.terminate()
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

        switch transport {
        case let .http(url, headers):
            try await httpNotification(
                url: url,
                headers: headers,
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
        switch transport {
        case let .http(url, headers):
            let id = nextID()
            return try await httpRPC(url: url, headers: headers, method: method, params: params, id: id)
        case let .stdio(command, arguments, environment):
            var lastError: Error?
            for attempt in 0 ..< maxReconnectAttempts {
                if stdioProcess == nil || isProcessTerminated {
                    if attempt > 0 {
                        try await Task.sleep(nanoseconds: UInt64(reconnectDelay * 1_000_000_000))
                    }
                    try restartStdioProcess(command: command, arguments: arguments, environment: environment)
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
        let details = obj["details"]

        guard case let .array(content) = obj["content"] else {
            return ToolOutput(content: jsonString(value), isError: isError, details: details)
        }

        let text = content.compactMap { item -> String? in
            guard
                case let .object(o) = item,
                case let .string(text) = o["text"] else { return nil }
            return text
        }.joined(separator: "\n")

        let output = text.isEmpty ? jsonString(value) : text
        return ToolOutput(content: output, isError: isError, details: details)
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
