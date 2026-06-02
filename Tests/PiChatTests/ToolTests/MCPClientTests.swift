import Foundation
@testable import PIChat
import Testing

// MARK: - Mock URLProtocol

final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: [(HTTPURLResponse, Data)]] = [:]
    nonisolated(unsafe) static var requests: [URLRequest] = []
    private static let lock = NSLock()

    static func enqueue(_ response: HTTPURLResponse, _ data: Data) {
        let key = response.url?.absoluteString ?? "*"
        lock.withLock {
            responses[key, default: []].append((response, data))
        }
    }

    static func reset() {
        lock.withLock {
            responses = [:]
            requests = []
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = request.url?.absoluteString ?? "*"
        Self.lock.withLock { Self.requests.append(request) }
        let pair: (HTTPURLResponse, Data)? = Self.lock.withLock {
            guard var queue = Self.responses[key], !queue.isEmpty else { return nil }
            let item = queue.removeFirst()
            Self.responses[key] = queue.isEmpty ? nil : queue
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
}

// MARK: - Helpers

func mockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return URLSession(configuration: config)
}

func makeHTTP(
    _ status: Int = 200,
    url: URL = URL(string: "http://test.mcp")!,
    headers: [String: String]? = nil
) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
}

func jsonData(_ value: Any) -> Data {
    // swiftlint:disable:next force_try
    try! JSONSerialization.data(withJSONObject: value)
}

// Enqueues the two responses MCPClient.fetchTools() needs:
// initialize → tools/list
func enqueueFetchTools(tools: [[String: Any]], url: URL = URL(string: "http://test.mcp")!) {
    MockURLProtocol.enqueue(makeHTTP(200, url: url), jsonData(["jsonrpc": "2.0", "id": 1, "result": [:] as [String: Any]]))
    MockURLProtocol.enqueue(makeHTTP(200, url: url), jsonData(["jsonrpc": "2.0", "id": 2, "result": ["tools": tools]]))
}

// MARK: - MCPToolInfo parsing

struct MCPToolInfoParseTests {
    @Test func parsesFullToolJSON() {
        let json: JSONValue = .object([
            "name": .string("search"),
            "description": .string("Search files"),
            "inputSchema": .object([
                "type": .string("object"),
                "properties": .object(["query": .object(["type": .string("string")])])
            ])
        ])
        let info = MCPToolInfo(json: json)
        #expect(info?.name == "search")
        #expect(info?.description == "Search files")
        #expect(info?.inputSchema["type"] == .string("object"))
    }

    @Test func parsesToolWithMissingDescription() {
        let json: JSONValue = .object(["name": .string("ping")])
        let info = MCPToolInfo(json: json)
        #expect(info?.name == "ping")
        #expect(info?.description == "")
    }

    @Test func returnsNilForMissingName() {
        let json: JSONValue = .object(["description": .string("no name")])
        #expect(MCPToolInfo(json: json) == nil)
    }

    @Test func returnsNilForNonObject() {
        #expect(MCPToolInfo(json: .string("bad")) == nil)
    }
}

// MARK: - MCPClientTool

@Suite(.serialized) struct MCPClientMockTests {
    struct MCPClientToolTests {
    @Test func definitionMapsCorrectly() {
        let info = MCPToolInfo(
            name: "read_file",
            description: "Reads a file",
            inputSchema: ["type": .string("object")]
        )
        let client = MCPClient(url: URL(string: "http://test.mcp")!)
        let tool = MCPClientTool(info: info, client: client)
        #expect(tool.definition.name == "read_file")
        #expect(tool.definition.description == "Reads a file")
        #expect(tool.definition.inputSchema["type"] == .string("object"))
    }

    @Test func definitionUsesNameWhenDescriptionIsEmpty() {
        let info = MCPToolInfo(name: "ping", description: "")
        let client = MCPClient(url: URL(string: "http://test.mcp")!)
        let tool = MCPClientTool(info: info, client: client)
        #expect(tool.definition.description == "ping")
    }

    @Test func executeReturnsToolTextResult() async throws {
        MockURLProtocol.reset()
        MockURLProtocol.enqueue(
            makeHTTP(headers: ["mcp-session-id": "session-123"]),
            jsonData([
                "jsonrpc": "2.0",
                "id": 1,
                "result": [
                    "protocolVersion": "2024-11-05",
                    "capabilities": [:] as [String: Any],
                    "serverInfo": ["name": "mock-mcp", "version": "1.0.0"]
                ]
            ])
        )
        MockURLProtocol.enqueue(
            makeHTTP(),
            jsonData([
                "jsonrpc": "2.0",
                "id": 2,
                "result": ["tools": [] as [Any]]
            ])
        )
        MockURLProtocol.enqueue(
            makeHTTP(),
            jsonData([
                "jsonrpc": "2.0",
                "id": 3,
                "result": ["content": [["type": "text", "text": "hello world"]]]
            ])
        )
        let info = MCPToolInfo(name: "greet", description: "Say hello")
        let client = MCPClient(url: URL(string: "http://test.mcp")!, session: mockSession())
        let tool = MCPClientTool(info: info, client: client)
        let call = ToolCall(id: "1", name: "greet", argumentsJSON: "{\"name\":\"world\"}")
        let result = try await tool.execute(call)
        #expect(result == "hello world")
    }

    @Test func executeHandlesEmptyArguments() async throws {
        MockURLProtocol.reset()
        MockURLProtocol.enqueue(
            makeHTTP(headers: ["mcp-session-id": "session-123"]),
            jsonData([
                "jsonrpc": "2.0",
                "id": 1,
                "result": [
                    "protocolVersion": "2024-11-05",
                    "capabilities": [:] as [String: Any],
                    "serverInfo": ["name": "mock-mcp", "version": "1.0.0"]
                ]
            ])
        )
        MockURLProtocol.enqueue(
            makeHTTP(),
            jsonData([
                "jsonrpc": "2.0",
                "id": 2,
                "result": ["tools": [] as [Any]]
            ])
        )
        MockURLProtocol.enqueue(
            makeHTTP(),
            jsonData(["jsonrpc": "2.0", "id": 3, "result": ["content": [["type": "text", "text": "ok"]]]])
        )
        let info = MCPToolInfo(name: "ping", description: "Ping")
        let client = MCPClient(url: URL(string: "http://test.mcp")!, session: mockSession())
        let tool = MCPClientTool(info: info, client: client)
        let call = ToolCall(id: "1", name: "ping", argumentsJSON: "{}")
        let result = try await tool.execute(call)
        #expect(result == "ok")
    }
}

// MARK: - MCPClient.fetchTools

    struct MCPClientFetchToolsTests {
    @Test func fetchToolsReturnsParsedTools() async throws {
        MockURLProtocol.reset()
        enqueueFetchTools(tools: [
            ["name": "read_file", "description": "Read a file", "inputSchema": ["type": "object"] as [String: Any]],
            ["name": "write_file", "description": "Write a file", "inputSchema": ["type": "object"] as [String: Any]]
        ])
        let client = MCPClient(url: URL(string: "http://test.mcp")!, session: mockSession())
        let tools = try await client.fetchTools()
        #expect(tools.count == 2)
        #expect(tools[0].name == "read_file")
        #expect(tools[1].name == "write_file")
    }

    @Test func fetchToolsReturnsEmptyForEmptyList() async throws {
        MockURLProtocol.reset()
        enqueueFetchTools(tools: [])
        let client = MCPClient(url: URL(string: "http://test.mcp")!, session: mockSession())
        let tools = try await client.fetchTools()
        #expect(tools.isEmpty)
    }

    @Test func fetchToolsThrowsOnHTTPError() async throws {
        MockURLProtocol.reset()
        MockURLProtocol.enqueue(makeHTTP(500), Data())
        let client = MCPClient(url: URL(string: "http://test.mcp")!, session: mockSession())
        do {
            _ = try await client.fetchTools()
            #expect(Bool(false), "Expected MCPClientError to be thrown")
        } catch let error as MCPClientError {
            if case let .httpError(code) = error {
                #expect(code == 500)
            } else {
                #expect(Bool(false), "Wrong error type: \(error)")
            }
        }
    }

    @Test func fetchToolsThrowsOnRPCError() async throws {
        MockURLProtocol.reset()
        MockURLProtocol.enqueue(
            makeHTTP(),
            jsonData(["jsonrpc": "2.0", "id": 1, "error": ["code": -32000, "message": "Server error"]])
        )
        let client = MCPClient(url: URL(string: "http://test.mcp")!, session: mockSession())
        do {
            _ = try await client.fetchTools()
            #expect(Bool(false), "Expected MCPClientError to be thrown")
        } catch let error as MCPClientError {
            if case let .rpcError(code, msg) = error {
                #expect(code == -32000)
                #expect(msg == "Server error")
            } else {
                #expect(Bool(false), "Wrong error type: \(error)")
            }
        }
    }

    @Test func fetchToolsSendsConfiguredHTTPHeaders() async throws {
        MockURLProtocol.reset()
        enqueueFetchTools(tools: [["name": "search", "description": "Search files"]])

        let client = MCPClient(
            url: URL(string: "http://test.mcp")!,
            headers: ["Authorization": "Bearer test-token", "X-Custom": "value"],
            session: mockSession()
        )

        _ = try await client.fetchTools()

        #expect(MockURLProtocol.requests.count == 2)
        #expect(MockURLProtocol.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer test-token" })
        #expect(MockURLProtocol.requests.allSatisfy { $0.value(forHTTPHeaderField: "X-Custom") == "value" })
    }

    @Test func fetchToolsReusesMCPSessionHeaderBetweenHTTPRequests() async throws {
        MockURLProtocol.reset()
        MockURLProtocol.enqueue(
            makeHTTP(headers: ["mcp-session-id": "session-123"]),
            jsonData([
                "jsonrpc": "2.0",
                "id": 1,
                "result": [
                    "protocolVersion": "2024-11-05",
                    "capabilities": [:] as [String: Any],
                    "serverInfo": ["name": "mattermost-mcp-server", "version": "0.1.0"]
                ]
            ])
        )
        MockURLProtocol.enqueue(
            makeHTTP(),
            jsonData([
                "jsonrpc": "2.0",
                "id": 2,
                "result": ["tools": [["name": "search_posts", "description": "Search posts"]]]
            ])
        )

        let client = MCPClient(
            url: URL(string: "http://test.mcp")!,
            headers: ["Authorization": "Bearer test-token"],
            session: mockSession()
        )

        let tools = try await client.fetchTools()

        #expect(tools.count == 1)
        #expect(MockURLProtocol.requests.count == 2)
        #expect(MockURLProtocol.requests[0].value(forHTTPHeaderField: "mcp-session-id") == nil)
        #expect(MockURLProtocol.requests[1].value(forHTTPHeaderField: "mcp-session-id") == "session-123")
    }

    @Test func fetchToolsParsesSSEPayloadWithoutTrailingBlankLine() async throws {
        MockURLProtocol.reset()
        MockURLProtocol.enqueue(
            makeHTTP(headers: ["Content-Type": "text/event-stream", "mcp-session-id": "session-123"]),
            Data(
                #"""
                event: message
                data: {"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2024-11-05","capabilities":{},"serverInfo":{"name":"mattermost-mcp-server","version":"0.1.0"}}}
                """#.utf8
            )
        )
        MockURLProtocol.enqueue(
            makeHTTP(headers: ["Content-Type": "text/event-stream"]),
            Data(
                #"""
                event: message
                data: {"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"search_posts","description":"Search posts"}]}}
                """#.utf8
            )
        )

        let client = MCPClient(
            url: URL(string: "http://test.mcp")!,
            headers: ["Authorization": "Bearer test-token"],
            session: mockSession()
        )

        let tools = try await client.fetchTools()

        #expect(tools.count == 1)
        #expect(tools.first?.name == "search_posts")
    }
}

#if os(macOS)
    // MARK: - MCPClient stdio

    struct MCPClientStdioTests {
        @Test func fetchToolsSurfacesStdioProcessErrorOutput() async throws {
            let scriptURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("mcp-stderr-\(UUID().uuidString).sh")
            let script = [
                "#!/bin/zsh",
                "print -u2 -- 'WEBDAV_URL environment variable is required'",
                "exit 1"
            ].joined(separator: "\n")
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: scriptURL) }
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            let client = MCPClient(command: scriptURL.path)

            do {
                _ = try await client.fetchTools()
                #expect(Bool(false), "Expected MCPClientError to be thrown")
            } catch let error as MCPClientError {
                if case let .processError(message) = error {
                    #expect(message.contains("WEBDAV_URL environment variable is required"))
                } else {
                    #expect(Bool(false), "Wrong error type: \(error)")
                }
            }
        }

        @Test func fetchToolsSupportsLegacyCommandStringWithArguments() async throws {
            let scriptURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("mcp-legacy-\(UUID().uuidString).rb")
            let script = [
                "#!/usr/bin/env ruby",
                "require 'json'",
                "$stdout.sync = true",
                "abort('missing arg') unless ARGV == ['mcp']",
                "STDIN.each_line do |line|",
                "  message = JSON.parse(line)",
                "  case message['method']",
                "  when 'initialize'",
                "    puts JSON.dump({ 'jsonrpc' => '2.0', 'id' => message['id'], 'result' => { 'protocolVersion' => '2024-11-05', 'capabilities' => { 'tools' => {} }, 'serverInfo' => { 'name' => 'legacy', 'version' => '1.0.0' } } })",
                "  when 'notifications/initialized'",
                "    next",
                "  when 'tools/list'",
                "    puts JSON.dump({ 'jsonrpc' => '2.0', 'id' => message['id'], 'result' => { 'tools' => [{ 'name' => 'ping', 'description' => 'Ping', 'inputSchema' => { 'type' => 'object' } }] } })",
                "  end",
                "end"
            ].joined(separator: "\n")
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: scriptURL) }
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            let client = MCPClient(command: "\(scriptURL.path) mcp")
            let tools = try await client.fetchTools()

            #expect(tools.count == 1)
            #expect(tools.first?.name == "ping")
        }
    }
#endif

}

// MARK: - MCPClientError descriptions

struct MCPClientErrorTests {
    @Test func errorDescriptions() {
        #expect(MCPClientError.invalidResponse.errorDescription == "Invalid MCP server response")
        #expect(MCPClientError.httpError(404).errorDescription == "MCP HTTP error 404")
        #expect(MCPClientError.rpcError(-1, "oops").errorDescription == "MCP error -1: oops")
        #expect(MCPClientError.processError("bad env").errorDescription == "bad env")
    }
}
