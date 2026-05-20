import Foundation
@testable import PIChat
import Testing

// MARK: - Mock URLProtocol

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [(HTTPURLResponse, Data)] = []
    private static let lock = NSLock()

    static func enqueue(_ response: HTTPURLResponse, _ data: Data) {
        lock.withLock { responses.append((response, data)) }
    }

    static func reset() {
        lock.withLock { responses = [] }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let pair = Self.lock.withLock {
            Self.responses.isEmpty ? nil : Self.responses.removeFirst()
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

private func mockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return URLSession(configuration: config)
}

private func makeHTTP(_ status: Int = 200) -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: "http://test.mcp")!, statusCode: status, httpVersion: nil, headerFields: nil)!
}

private func jsonData(_ value: Any) -> Data {
    // swiftlint:disable:next force_try
    try! JSONSerialization.data(withJSONObject: value)
}

// Enqueues the three responses MCPClient.fetchTools() needs:
// initialize → notification → tools/list
private func enqueueFetchTools(tools: [[String: Any]]) {
    MockURLProtocol.enqueue(makeHTTP(), jsonData(["jsonrpc": "2.0", "id": 1, "result": [:] as [String: Any]]))
    MockURLProtocol.enqueue(makeHTTP(), Data()) // notification ACK (ignored)
    MockURLProtocol.enqueue(makeHTTP(), jsonData(["jsonrpc": "2.0", "id": 2, "result": ["tools": tools]]))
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
            makeHTTP(),
            jsonData([
                "jsonrpc": "2.0",
                "id": 1,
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
            makeHTTP(),
            jsonData(["jsonrpc": "2.0", "id": 1, "result": ["content": [["type": "text", "text": "ok"]]]])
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
}

// MARK: - MCPClientError descriptions

struct MCPClientErrorTests {
    @Test func errorDescriptions() {
        #expect(MCPClientError.invalidResponse.errorDescription == "Invalid MCP server response")
        #expect(MCPClientError.httpError(404).errorDescription == "MCP HTTP error 404")
        #expect(MCPClientError.rpcError(-1, "oops").errorDescription == "MCP error -1: oops")
    }
}
