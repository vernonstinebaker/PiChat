import Foundation
@testable import PiChat
import Testing

struct MCPServerCharacterizationTests {
    private func decodeServer(_ json: String) throws -> MCPServer {
        try JSONDecoder().decode(MCPServer.self, from: Data(json.utf8))
    }

    @Test func `decodes httpSSE payload with flat transport keys`() throws {
        let server = try decodeServer(
            """
            {
              "id": "http-1",
              "name": "HTTP Server",
              "transport": "httpSSE",
              "enabled": true,
              "url": "https://example.com/mcp",
              "headers": {"Authorization": "Bearer token"},
              "toolPrefix": "remote"
            }
            """
        )

        #expect(server.id == "http-1")
        #expect(server.name == "HTTP Server")
        #expect(
            server.transportConfig == .http(
                url: "https://example.com/mcp",
                headers: ["Authorization": "Bearer token"]
            )
        )
        #expect(server.enabled)
        #expect(server.toolPrefix == "remote")
    }

    @Test func `decodes streamable_http alias`() throws {
        let server = try decodeServer(
            """
            {
              "id": "http-2",
              "name": "Mattermost",
              "transport": "streamable_http",
              "enabled": true,
              "url": "https://example.com/mcp"
            }
            """
        )

        #expect(server.transportConfig == .http(url: "https://example.com/mcp", headers: [:]))
    }

    @Test func `decodes streamableHTTP and http aliases`() throws {
        let streamableHTTP = try decodeServer(
            """
            {"id":"a","name":"a","transport":"streamableHTTP","url":"https://a.example/mcp"}
            """
        )
        let plainHTTP = try decodeServer(
            """
            {"id":"b","name":"b","transport":"http","url":"https://b.example/mcp"}
            """
        )

        #expect(streamableHTTP.transportConfig == .http(url: "https://a.example/mcp", headers: [:]))
        #expect(plainHTTP.transportConfig == .http(url: "https://b.example/mcp", headers: [:]))
    }

    @Test func `decodes stdio payload with command arguments and environment`() throws {
        let server = try decodeServer(
            """
            {
              "id": "stdio-1",
              "name": "Local Server",
              "transport": "stdio",
              "enabled": false,
              "command": "/usr/local/bin/mcp-server",
              "arguments": ["--verbose", "--port", "9000"],
              "environment": {"TOKEN": "secret", "DEBUG": "1"},
              "toolPrefix": "local"
            }
            """
        )

        #expect(server.id == "stdio-1")
        #expect(
            server.transportConfig == .stdio(
                command: "/usr/local/bin/mcp-server",
                arguments: ["--verbose", "--port", "9000"],
                environment: ["TOKEN": "secret", "DEBUG": "1"]
            )
        )
        #expect(!server.enabled)
        #expect(server.toolPrefix == "local")
    }

    @Test func `decodes legacy payload missing transport as httpSSE`() throws {
        let server = try decodeServer(
            """
            {
              "id": "legacy",
              "name": "Legacy",
              "url": "https://legacy.example/mcp"
            }
            """
        )

        #expect(server.transportConfig == .http(url: "https://legacy.example/mcp", headers: [:]))
        #expect(server.enabled)
        #expect(server.toolPrefix.isEmpty)
    }

    @Test func `rejects unknown transport`() {
        #expect(throws: (any Error).self) {
            _ = try decodeServer(
                """
                {"id":"bad","name":"Bad","transport":"websocket","url":"ws://example.com"}
                """
            )
        }
    }

    @Test func `detail text describes http url`() throws {
        let server = try decodeServer(
            """
            {"id":"h","name":"H","transport":"httpSSE","url":"https://example.com/mcp"}
            """
        )
        #expect(server.detailText == "https://example.com/mcp")
    }

    @Test func `detail text joins stdio command and arguments`() throws {
        let server = try decodeServer(
            """
            {
              "id":"s","name":"S","transport":"stdio",
              "command":"/usr/local/bin/server","arguments":["--port","9000"]
            }
            """
        )
        #expect(server.detailText == "/usr/local/bin/server --port 9000")
    }

    @Test func `detail text handles partial and empty stdio fields`() throws {
        let commandOnly = try decodeServer(
            """
            {"id":"s1","name":"S1","transport":"stdio","command":"/bin/server"}
            """
        )
        let argumentsOnly = try decodeServer(
            """
            {"id":"s2","name":"S2","transport":"stdio","arguments":["--flag"]}
            """
        )
        let empty = try decodeServer(
            """
            {"id":"s3","name":"S3","transport":"stdio"}
            """
        )

        #expect(commandOnly.detailText == "/bin/server")
        #expect(argumentsOnly.detailText == "--flag")
        #expect(empty.detailText == "")
    }

    @Test func `encoded server decodes back to the same transport config`() throws {
        let original = MCPServer(
            id: "round-trip",
            name: "Round Trip",
            transportConfig: .stdio(
                command: "/bin/tool",
                arguments: ["--serve"],
                environment: ["A": "B"]
            ),
            enabled: true,
            toolPrefix: "rt"
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(MCPServer.self, from: data)

        #expect(decoded.id == original.id)
        #expect(decoded.name == original.name)
        #expect(decoded.transportConfig == original.transportConfig)
        #expect(decoded.enabled == original.enabled)
        #expect(decoded.toolPrefix == "rt")
    }

    @Test func `transport config decodes and encodes flat payload`() throws {
        let flat = Data(
            """
            {
              "transport": "streamable_http",
              "url": "https://example.com/mcp",
              "headers": {"X-Test": "1"}
            }
            """.utf8
        )
        let config = try JSONDecoder().decode(MCPTransportConfig.self, from: flat)
        #expect(config == .http(url: "https://example.com/mcp", headers: ["X-Test": "1"]))

        let encoded = try JSONEncoder().encode(config)
        let roundTrip = try JSONDecoder().decode(MCPTransportConfig.self, from: encoded)
        #expect(roundTrip == config)
    }
}

private typealias TransportStateMockURLProtocol = TestURLProtocol<MCPClientTransportStateTests>

private func makeTransportStateSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [TransportStateMockURLProtocol.self]
    return URLSession(configuration: config)
}

@Suite(.serialized) struct MCPClientTransportStateTests {
    @Test func `http init stores http state`() async throws {
        let url = try #require(URL(string: "http://test.mcp"))
        let client = MCPClient(url: url, headers: ["X-Test": "1"])
        let state = await client.transportState

        switch state {
        case let .http(http):
            #expect(http.url == url)
            #expect(http.headers == ["X-Test": "1"])
            #expect(http.sessionID == nil)
        case .stdio:
            #expect(Bool(false), "Expected HTTP transport state")
        }
        #expect(await client.isProcessTerminated)
    }

    @Test func `stdio init stores stdio state without process`() async {
        let client = MCPClient(
            command: "/bin/echo",
            arguments: ["hello"],
            environment: ["A": "B"]
        )
        let state = await client.transportState

        switch state {
        case let .stdio(stdio):
            #expect(stdio.command == "/bin/echo")
            #expect(stdio.arguments == ["hello"])
            #expect(stdio.environment == ["A": "B"])
            #expect(stdio.process == nil)
        case .http:
            #expect(Bool(false), "Expected stdio transport state")
        }
        #expect(await client.isProcessTerminated)
    }

    @Test func `http client terminate is safe`() async throws {
        let client = try MCPClient(url: #require(URL(string: "http://test.mcp")))
        await client.terminate()
        #expect(await client.isProcessTerminated)
    }

    @Test func `stdio client before start terminate is safe`() async {
        let client = MCPClient(command: "/bin/echo")
        await client.terminate()
        #expect(await client.isProcessTerminated)
    }

    @Test func `http SSE rpc error surfaces as rpc error`() async throws {
        TransportStateMockURLProtocol.reset()
        TransportStateMockURLProtocol.enqueue(
            makeHTTP(headers: ["Content-Type": "text/event-stream"]),
            Data(
                """
                data: {"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"Method not found"}}
                """.utf8
            )
        )
        let client = try MCPClient(url: #require(URL(string: "http://test.mcp")), session: makeTransportStateSession())

        do {
            _ = try await client.fetchTools()
            #expect(Bool(false), "Expected MCPClientError to be thrown")
        } catch let error as MCPClientError {
            guard case let .rpcError(code, message) = error else {
                #expect(Bool(false), "Wrong error type: \(error)")
                return
            }
            #expect(code == -32601)
            #expect(message == "Method not found")
        }
    }

    @Test func `malformed SSE payload throws invalid response`() async throws {
        TransportStateMockURLProtocol.reset()
        TransportStateMockURLProtocol.enqueue(
            makeHTTP(headers: ["Content-Type": "text/event-stream"]),
            Data("data: not-json\n".utf8)
        )
        let client = try MCPClient(url: #require(URL(string: "http://test.mcp")), session: makeTransportStateSession())

        do {
            _ = try await client.fetchTools()
            #expect(Bool(false), "Expected MCPClientError to be thrown")
        } catch let error as MCPClientError {
            guard case .invalidResponse = error else {
                #expect(Bool(false), "Wrong error type: \(error)")
                return
            }
        }
    }

    @Test func `network failure propagates error`() async throws {
        TransportStateMockURLProtocol.reset()
        let client = try MCPClient(url: #require(URL(string: "http://test.mcp")), session: makeTransportStateSession())

        await #expect(throws: (any Error).self) {
            _ = try await client.fetchTools()
        }
    }
}
