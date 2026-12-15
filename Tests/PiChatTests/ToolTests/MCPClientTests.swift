import Foundation
@testable import PiChat
import Testing

// MARK: - Helpers

typealias MockURLProtocol = TestURLProtocol<MCPClientMockTests>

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

/// Enqueues the two responses MCPClient.fetchTools() needs:
/// initialize → tools/list
func enqueueFetchTools(tools: [[String: Any]], url: URL = URL(string: "http://test.mcp")!) {
    MockURLProtocol.enqueue(
        makeHTTP(200, url: url),
        jsonData(["jsonrpc": "2.0", "id": 1, "result": [:] as [String: Any]])
    )
    enqueueInitializedAck(url: url)
    MockURLProtocol.enqueue(makeHTTP(200, url: url), jsonData(["jsonrpc": "2.0", "id": 2, "result": ["tools": tools]]))
}

func enqueueInitializedAck(url: URL = URL(string: "http://test.mcp")!) {
    MockURLProtocol.enqueue(makeHTTP(200, url: url), Data())
}

private let rubyReadMCP = """
def read_mcp
  header = STDIN.gets
  return nil if header.nil?
  if header.start_with?('Content-Length:')
    length = header[/\\d+/].to_i
    while (line = STDIN.gets)
      break if line.strip.empty?
    end
    JSON.parse(STDIN.read(length))
  else
    JSON.parse(header)
  end
end
"""

// MARK: - MCPToolInfo parsing

struct MCPStdioCodecTests {
    @Test func `encodes newline delimited frame`() throws {
        let data = try MCPStdioCodec.encode(.object(["ok": .bool(true)]))
        let text = String(data: data, encoding: .utf8) ?? ""
        // MCP stdio transport frames messages as newline-delimited JSON;
        // LSP-style Content-Length framing deadlocks spec-compliant servers.
        #expect(text.hasSuffix("\n"))
        #expect(!text.contains("Content-Length:"))
        #expect(text.contains("\"ok\""))
    }

    @Test func `extracts newline delimited payload`() throws {
        var buffer = try MCPStdioCodec.encode(.object(["id": .int(1)]))
        let payload = MCPStdioCodec.extract(from: &buffer)
        #expect(payload != nil)
        #expect(buffer.isEmpty)
        let json = try #require(payload.flatMap { String(data: $0, encoding: .utf8) })
        #expect(json.contains("\"id\""))
    }

    @Test func `extracts content length fallback`() {
        var buffer = Data("Content-Length: 8\r\n\r\n{\"id\":2}\n".utf8)
        let payload = MCPStdioCodec.extract(from: &buffer)
        #expect(String(data: payload ?? Data(), encoding: .utf8) == "{\"id\":2}")
        #expect(String(data: buffer, encoding: .utf8) == "\n")
    }
}

struct MCPToolInfoParseTests {
    @Test func `parses full tool JSON`() {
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

    @Test func `parses tool with missing description`() {
        let json: JSONValue = .object(["name": .string("ping")])
        let info = MCPToolInfo(json: json)
        #expect(info?.name == "ping")
        #expect(info?.description == "")
    }

    @Test func `returns nil for missing name`() {
        let json: JSONValue = .object(["description": .string("no name")])
        #expect(MCPToolInfo(json: json) == nil)
    }

    @Test func `returns nil for non object`() {
        #expect(MCPToolInfo(json: .string("bad")) == nil)
    }
}

// MARK: - MCPClientTool

@Suite(.serialized) struct MCPStdioProcessTests {
    /// Writes a fake MCP stdio server that speaks newline-delimited JSON,
    /// like spec-compliant servers do.
    private func makeFakeServer() throws -> String {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fake-mcp-\(UUID().uuidString).sh")
        let script = """
        #!/bin/sh
        while IFS= read -r line; do
          case "$line" in
            *'"initialize"'*)
              resp='{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2024-11-05","capabilities":{},"serverInfo":{"name":"fake","version":"1"}}}'
              printf '%s\\n' "$resp"
              ;;
            *'"tools/list"'*)
              resp='{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"echo_tool","description":"Echoes input","inputSchema":{"type":"object"}}]}}'
              printf '%s\\n' "$resp"
              ;;
          esac
        done
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    @Test func `fetch tools over stdio using newline framing`() async throws {
        let path = try makeFakeServer()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let client = MCPClient(command: path)

        // Fail fast instead of hanging if the write framing regresses.
        let result = try await withThrowingTaskGroup(of: [MCPToolInfo].self) { group in
            group.addTask { try await client.fetchTools() }
            group.addTask {
                try await Task.sleep(for: .seconds(10))
                await client.terminate()
                throw MCPClientError.processError("stdio fetch timed out")
            }
            guard let first = try await group.next() else {
                throw MCPClientError.invalidResponse
            }
            group.cancelAll()
            return first
        }
        await client.terminate()
        #expect(result.map(\.name) == ["echo_tool"])
    }

    /// Writes a fake MCP stdio server that answers the SECOND request first
    /// (delaying the first), exposing response cross-wiring when calls run
    /// concurrently against one server.
    private func makeReorderingServer() throws -> String {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("reorder-mcp-\(UUID().uuidString).sh")
        let script = """
        #!/bin/sh
        while IFS= read -r line; do
          rid=$(printf '%s' "$line" | sed -n 's/.*"id":\\([0-9]*\\).*/\\1/p')
          case "$line" in
            *'"initialize"'*)
              printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2024-11-05","capabilities":{},"serverInfo":{"name":"reorder","version":"1"}}}\\n' "$rid"
              ;;
            *'"tools/list"'*)
              printf '{"jsonrpc":"2.0","id":%s,"result":{"tools":[{"name":"pick","description":"picks","inputSchema":{"type":"object"}}]}}\\n' "$rid"
              ;;
            *'"which":"first"'*)
              sleep 2
              printf '{"jsonrpc":"2.0","id":%s,"result":{"content":[{"type":"text","text":"answer-first"}]}}\\n' "$rid"
              ;;
            *'"which":"second"'*)
              printf '{"jsonrpc":"2.0","id":%s,"result":{"content":[{"type":"text","text":"answer-second"}]}}\\n' "$rid"
              ;;
          esac
        done
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    @Test func `concurrent calls receive their own responses`() async throws {
        let path = try makeReorderingServer()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let client = MCPClient(command: path)
        _ = try await client.fetchTools()

        async let first = client.callTool(name: "pick", arguments: ["which": .string("first")])
        async let second = client.callTool(name: "pick", arguments: ["which": .string("second")])
        let (a, b) = try await (first, second)

        await client.terminate()
        #expect(a == "answer-first", "first call must get its own response, got: \(a)")
        #expect(b == "answer-second", "second call must get its own response, got: \(b)")
    }

    /// Agent-level regression: a provider that emits TWO tool calls in one
    /// turn (the parallel-fanout shape DeepSeek produces) must get each
    /// call's own result even when the server answers out of order.
    @Test func `agent parallel tool calls keep results matched end to end`() async throws {
        let path = try makeReorderingServer()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let client = MCPClient(command: path)
        let infos = try await client.fetchTools()
        let pick = try MCPClientTool(info: #require(infos.first { $0.name == "pick" }), client: client, prefix: "")

        final class TwoCallProvider: Provider {
            let name = "two-call"
            let modelID = "two-call"
            func stream(
                model: String,
                messages: [Message],
                tools: [ToolDefinition],
                options: StreamOptions
            ) -> AsyncThrowingStream<StreamEvent, Error> {
                AsyncThrowingStream { continuation in
                    continuation.yield(.start)
                    continuation.yield(.toolCallStart(id: "call_first", name: "pick"))
                    continuation.yield(.toolCallDelta(delta: #"{"which":"first"}"#))
                    continuation.yield(.toolCallEnd)
                    continuation.yield(.toolCallStart(id: "call_second", name: "pick"))
                    continuation.yield(.toolCallDelta(delta: #"{"which":"second"}"#))
                    continuation.yield(.toolCallEnd)
                    continuation.yield(.done(finishReason: .toolCalls))
                    continuation.finish()
                }
            }
        }

        let agent = Agent(
            provider: TwoCallProvider(),
            tools: ToolRegistry(tools: [pick]),
            config: AgentConfig(maxToolIterations: 3)
        )

        for try await _ in agent.run(input: "pick both") {}

        let finalMessages = await agent.messages
        await client.terminate()
        let first = finalMessages.first { $0.toolCallID == "call_first" }
        let second = finalMessages.first { $0.toolCallID == "call_second" }
        #expect(first?.contentText == "answer-first", "got: \(first?.contentText ?? "nil")")
        #expect(second?.contentText == "answer-second", "got: \(second?.contentText ?? "nil")")
    }
}

@Suite(.serialized) struct MCPClientMockTests {
    struct MCPClientToolTests {
        @Test func `definition maps correctly`() throws {
            let info = MCPToolInfo(
                name: "read_file",
                description: "Reads a file",
                inputSchema: ["type": .string("object")]
            )
            let client = try MCPClient(url: #require(URL(string: "http://test.mcp")))
            let tool = MCPClientTool(info: info, client: client)
            #expect(tool.definition.name == "read_file")
            #expect(tool.definition.description == "Reads a file")
            #expect(tool.definition.inputSchema["type"] == .string("object"))
        }

        @Test func `definition uses name when description is empty`() throws {
            let info = MCPToolInfo(name: "ping", description: "")
            let client = try MCPClient(url: #require(URL(string: "http://test.mcp")))
            let tool = MCPClientTool(info: info, client: client)
            #expect(tool.definition.description == "ping")
        }

        @Test func `execute returns tool text result`() async throws {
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
            enqueueInitializedAck()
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
            let client = try MCPClient(url: #require(URL(string: "http://test.mcp")), session: mockSession())
            let tool = MCPClientTool(info: info, client: client)
            let call = ToolCall(id: "1", name: "greet", argumentsJSON: "{\"name\":\"world\"}")
            let result = try await tool.execute(call)
            #expect(result == "hello world")
        }

        @Test func `execute handles empty arguments`() async throws {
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
            enqueueInitializedAck()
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
            let client = try MCPClient(url: #require(URL(string: "http://test.mcp")), session: mockSession())
            let tool = MCPClientTool(info: info, client: client)
            let call = ToolCall(id: "1", name: "ping", argumentsJSON: "{}")
            let result = try await tool.execute(call)
            #expect(result == "ok")
        }

        @Test func `execute output preserves MCP error flag`() async throws {
            MockURLProtocol.reset()
            MockURLProtocol.enqueue(
                makeHTTP(headers: ["mcp-session-id": "session-123"]),
                jsonData([
                    "jsonrpc": "2.0",
                    "id": 1,
                    "result": ["protocolVersion": "2024-11-05", "capabilities": [:] as [String: Any]]
                ])
            )
            enqueueInitializedAck()
            MockURLProtocol.enqueue(makeHTTP(), jsonData(["jsonrpc": "2.0", "id": 2, "result": ["tools": [] as [Any]]]))
            MockURLProtocol.enqueue(
                makeHTTP(),
                jsonData([
                    "jsonrpc": "2.0",
                    "id": 3,
                    "result": [
                        "content": [["type": "text", "text": "MissingParam"]],
                        "isError": true
                    ]
                ])
            )

            let info = MCPToolInfo(name: "fail", description: "Fails")
            let client = try MCPClient(url: #require(URL(string: "http://test.mcp")), session: mockSession())
            let tool = MCPClientTool(info: info, client: client)
            let output = try await tool.executeOutput(ToolCall(id: "1", name: "fail", argumentsJSON: "{}"))

            #expect(output.content == "MissingParam")
            #expect(output.isError)
        }

        @Test func `execute returns JSON when MCP content has no text`() async throws {
            MockURLProtocol.reset()
            MockURLProtocol.enqueue(
                makeHTTP(headers: ["mcp-session-id": "session-123"]),
                jsonData([
                    "jsonrpc": "2.0",
                    "id": 1,
                    "result": ["protocolVersion": "2024-11-05", "capabilities": [:] as [String: Any]]
                ])
            )
            enqueueInitializedAck()
            MockURLProtocol.enqueue(makeHTTP(), jsonData(["jsonrpc": "2.0", "id": 2, "result": ["tools": [] as [Any]]]))
            MockURLProtocol.enqueue(
                makeHTTP(),
                jsonData([
                    "jsonrpc": "2.0",
                    "id": 3,
                    "result": [
                        "content": [["type": "json", "json": ["bucket": "To-Do"] as [String: Any]]]
                    ]
                ])
            )

            let info = MCPToolInfo(name: "structured", description: "Returns structured content")
            let client = try MCPClient(url: #require(URL(string: "http://test.mcp")), session: mockSession())
            let tool = MCPClientTool(info: info, client: client)
            let result = try await tool.execute(ToolCall(id: "1", name: "structured", argumentsJSON: "{}"))

            #expect(result.contains("bucket"))
            #expect(result.contains("To-Do"))
        }
    }

    // MARK: - MCPClient.fetchTools

    struct MCPClientFetchToolsTests {
        @Test func `fetch tools returns parsed tools`() async throws {
            MockURLProtocol.reset()
            enqueueFetchTools(tools: [
                ["name": "read_file", "description": "Read a file", "inputSchema": ["type": "object"] as [String: Any]],
                [
                    "name": "write_file",
                    "description": "Write a file",
                    "inputSchema": ["type": "object"] as [String: Any]
                ]
            ])
            let client = try MCPClient(url: #require(URL(string: "http://test.mcp")), session: mockSession())
            let tools = try await client.fetchTools()
            #expect(tools.count == 2)
            #expect(tools[0].name == "read_file")
            #expect(tools[1].name == "write_file")
        }

        @Test func `fetch tools posts initialized notification`() async throws {
            MockURLProtocol.reset()
            enqueueFetchTools(tools: [])
            let client = try MCPClient(url: #require(URL(string: "http://test.mcp")), session: mockSession())
            _ = try await client.fetchTools()
            #expect(MockURLProtocol.requests.count == 3)
            #expect(
                MockURLProtocol.requests.contains {
                    $0.value(forHTTPHeaderField: "X-MCP-Notification") == "notifications/initialized"
                }
            )
        }

        @Test func `fetch tools returns empty for empty list`() async throws {
            MockURLProtocol.reset()
            enqueueFetchTools(tools: [])
            let client = try MCPClient(url: #require(URL(string: "http://test.mcp")), session: mockSession())
            let tools = try await client.fetchTools()
            #expect(tools.isEmpty)
        }

        @Test func `fetch tools throws on HTTP error`() async throws {
            MockURLProtocol.reset()
            MockURLProtocol.enqueue(makeHTTP(500), Data())
            let client = try MCPClient(url: #require(URL(string: "http://test.mcp")), session: mockSession())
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

        @Test func `fetch tools throws on RPC error`() async throws {
            MockURLProtocol.reset()
            MockURLProtocol.enqueue(
                makeHTTP(),
                jsonData(["jsonrpc": "2.0", "id": 1, "error": ["code": -32000, "message": "Server error"]])
            )
            let client = try MCPClient(url: #require(URL(string: "http://test.mcp")), session: mockSession())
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

        @Test func `fetch tools sends configured HTTP headers`() async throws {
            MockURLProtocol.reset()
            enqueueFetchTools(tools: [["name": "search", "description": "Search files"]])

            let client = try MCPClient(
                url: #require(URL(string: "http://test.mcp")),
                headers: ["Authorization": "Bearer test-token", "X-Custom": "value"],
                session: mockSession()
            )

            _ = try await client.fetchTools()

            #expect(MockURLProtocol.requests.count == 3)
            #expect(MockURLProtocol.requests
                .allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer test-token" })
            #expect(MockURLProtocol.requests.allSatisfy { $0.value(forHTTPHeaderField: "X-Custom") == "value" })
        }

        @Test func `fetch tools reuses MCP session header between HTTP requests`() async throws {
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
            enqueueInitializedAck()
            MockURLProtocol.enqueue(
                makeHTTP(),
                jsonData([
                    "jsonrpc": "2.0",
                    "id": 2,
                    "result": ["tools": [["name": "search_posts", "description": "Search posts"]]]
                ])
            )

            let client = try MCPClient(
                url: #require(URL(string: "http://test.mcp")),
                headers: ["Authorization": "Bearer test-token"],
                session: mockSession()
            )

            let tools = try await client.fetchTools()

            #expect(tools.count == 1)
            #expect(MockURLProtocol.requests.count == 3)
            #expect(MockURLProtocol.requests[0].value(forHTTPHeaderField: "mcp-session-id") == nil)
            #expect(MockURLProtocol.requests[2].value(forHTTPHeaderField: "mcp-session-id") == "session-123")
            let state = await client.transportState
            if case let .http(http) = state {
                #expect(http.sessionID == "session-123")
            } else {
                #expect(Bool(false), "Expected HTTP transport state")
            }
        }

        @Test func `fetch tools parses SSE payload without trailing blank line`() async throws {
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
            enqueueInitializedAck()
            MockURLProtocol.enqueue(
                makeHTTP(headers: ["Content-Type": "text/event-stream"]),
                Data(
                    #"""
                    event: message
                    data: {"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"search_posts","description":"Search posts"}]}}
                    """#.utf8
                )
            )

            let client = try MCPClient(
                url: #require(URL(string: "http://test.mcp")),
                headers: ["Authorization": "Bearer test-token"],
                session: mockSession()
            )

            let tools = try await client.fetchTools()

            #expect(tools.count == 1)
            #expect(tools.first?.name == "search_posts")
        }
    }

    // MARK: - MCPClient stdio

    struct MCPClientStdioTests {
        @Test func `fetch tools surfaces stdio process error output`() async throws {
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

        @Test func `fetch tools supports legacy command string with arguments`() async throws {
            let scriptURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("mcp-legacy-\(UUID().uuidString).rb")
            let script = [
                "#!/usr/bin/env ruby",
                "require 'json'",
                "$stdout.sync = true",
                "abort('missing arg') unless ARGV == ['mcp']",
                rubyReadMCP,
                "while (message = read_mcp)",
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

        @Test(.timeLimit(.minutes(1))) func `fetch tools drains large stderr while waiting for stdout`() async throws {
            let scriptURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("mcp-noisy-\(UUID().uuidString).rb")
            let script = [
                "#!/usr/bin/env ruby",
                "require 'json'",
                "$stdout.sync = true",
                "$stderr.sync = true",
                "STDERR.write('x' * 1_000_000)",
                rubyReadMCP,
                "while (message = read_mcp)",
                "  case message['method']",
                "  when 'initialize'",
                "    puts JSON.dump({ 'jsonrpc' => '2.0', 'id' => message['id'], 'result' => { 'protocolVersion' => '2024-11-05', 'capabilities' => { 'tools' => {} }, 'serverInfo' => { 'name' => 'noisy', 'version' => '1.0.0' } } })",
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

            let client = MCPClient(command: scriptURL.path)
            let tools = try await client.fetchTools()

            #expect(tools.count == 1)
            #expect(tools.first?.name == "ping")
        }

        @Test func `is process terminated detects dead process`() async throws {
            let scriptURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("mcp-resilient-\(UUID().uuidString).rb")
            let script = [
                "#!/usr/bin/env ruby",
                "require 'json'",
                "$stdout.sync = true",
                rubyReadMCP,
                "while (message = read_mcp)",
                "  case message['method']",
                "  when 'initialize'",
                "    puts JSON.dump({ 'jsonrpc' => '2.0', 'id' => message['id'], 'result' => { 'protocolVersion' => '2024-11-05', 'capabilities' => { 'tools' => {} }, 'serverInfo' => { 'name' => 'resilient', 'version' => '1.0.0' } } })",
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

            let client = MCPClient(command: scriptURL.path)
            _ = try await client.fetchTools()
            #expect(await client.isProcessTerminated == false)
            let state = await client.transportState
            if case let .stdio(stdio) = state {
                #expect(stdio.process != nil)
            } else {
                #expect(Bool(false), "Expected stdio transport state")
            }

            await client.terminate()
            try? await Task.sleep(nanoseconds: 100_000_000)
            #expect(await client.isProcessTerminated == true)
        }

        @Test func `auto reconnect restarts terminated process`() async throws {
            let counterFile = FileManager.default.temporaryDirectory
                .appendingPathComponent("mcp-counter-\(UUID().uuidString).txt")
            let scriptURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("mcp-reconnect-\(UUID().uuidString).rb")
            let script = [
                "#!/usr/bin/env ruby",
                "require 'json'",
                "$stdout.sync = true",
                "counter_file = '\(counterFile.path)'",
                "counter = File.exist?(counter_file) ? File.read(counter_file).to_i : 0",
                "File.write(counter_file, (counter + 1).to_s)",
                "initialized = false",
                rubyReadMCP,
                "while (message = read_mcp)",
                "  case message['method']",
                "  when 'initialize'",
                "    initialized = true",
                "    res = { 'jsonrpc' => '2.0', 'id' => message['id'] }",
                "    res['result'] = { 'protocolVersion' => '2024-11-05', 'capabilities' => {} }",
                "    res['result']['serverInfo'] = { 'name' => 'reconnect', 'version' => '1.0.0' }",
                "    puts JSON.dump(res)",
                "  when 'notifications/initialized'",
                "    next",
                "  else",
                "    if !initialized",
                "      STDERR.puts 'Error: Request received before initialize'",
                "      exit 2",
                "    end",
                "    case message['method']",
                "    when 'tools/list'",
                "      if counter == 0",
                "        exit 1",
                "      else",
                "        res = { 'jsonrpc' => '2.0', 'id' => message['id'] }",
                "        res['result'] = { 'tools' => [{ 'name' => 'pong', 'description' => 'Pong' }] }",
                "        res['result']['tools'].first['inputSchema'] = { 'type' => 'object' }",
                "        puts JSON.dump(res)",
                "      end",
                "    end",
                "  end",
                "end"
            ].joined(separator: "\n")
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            defer {
                try? FileManager.default.removeItem(at: scriptURL)
                try? FileManager.default.removeItem(at: counterFile)
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            let client = MCPClient(command: scriptURL.path)
            await client.setReconnectDelay(0.1)
            let tools = try await client.fetchTools()
            #expect(tools.count == 1)
            #expect(tools.first?.name == "pong")
        }

        @Test func `stdio process inherits app settings path`() async throws {
            let scriptURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("mcp-path-\(UUID().uuidString).sh")
            let script = [
                "#!/bin/zsh",
                "echo \"$PATH\" >&2",
                "exit 1"
            ].joined(separator: "\n")
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: scriptURL) }
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            let testPath = "/var/tmp/pichat-test-path-\(UUID().uuidString)"
            AppSettings.additionalPathEntries = [testPath]
            defer { AppSettings.additionalPathEntries = [] }

            let client = MCPClient(command: scriptURL.path)
            do {
                _ = try await client.fetchTools()
                #expect(Bool(false), "Expected process to exit with error")
            } catch let error as MCPClientError {
                if case let .processError(message) = error {
                    #expect(message.contains(testPath), "Expected PATH to contain \(testPath) but got: \(message)")
                } else {
                    #expect(Bool(false), "Unexpected error type: \(error)")
                }
            } catch {
                #expect(Bool(false), "Unexpected error: \(error)")
            }
        }
    }
}

// MARK: - MCPClientError descriptions

struct MCPClientErrorTests {
    @Test func `error descriptions`() {
        #expect(MCPClientError.invalidResponse.errorDescription == "Invalid MCP server response")
        #expect(MCPClientError.httpError(404).errorDescription == "MCP HTTP error 404")
        #expect(MCPClientError.rpcError(-1, "oops").errorDescription == "MCP error -1: oops")
        #expect(MCPClientError.processError("bad env").errorDescription == "bad env")
    }
}
