import Foundation
@testable import PiChat
import Testing

// MARK: - URLProtocol serving scripted SSE

private final class ServedModelURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var sse: String = ""
    nonisolated(unsafe) static var lock = NSLock()

    static func reset(_ sse: String) {
        lock.withLock { self.sse = sse }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let body = Self.lock.withLock { Self.sse }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - Provider-level served-model emission

@Suite(.serialized) struct ServedModelProviderTests {
    private func makeProvider() throws -> OpenAIProvider {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ServedModelURLProtocol.self]
        return try OpenAIProvider(
            name: "served-model-test",
            modelID: "requested-model",
            baseURL: #require(URL(string: "http://served.local")),
            sessionConfiguration: config
        )
    }

    @Test func `emits served model once when chunks carry model field`() async throws {
        ServedModelURLProtocol.reset(
            "data: {\"id\":\"1\",\"model\":\"actually-served-model\",\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":\"hi\"},\"finish_reason\":null}]}\n\n"
                + "data: {\"id\":\"1\",\"model\":\"actually-served-model\",\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n"
                + "data: [DONE]\n\n"
        )
        let provider = try makeProvider()

        var servedModelEvents: [String] = []
        var doneSeen = false
        for try await event in provider.stream(
            model: "requested-model", messages: [], tools: [], options: StreamOptions()
        ) {
            switch event {
            case let .servedModel(model):
                servedModelEvents.append(model)
            case .done:
                doneSeen = true
            default:
                break
            }
        }

        #expect(servedModelEvents == ["actually-served-model"])
        #expect(doneSeen)
    }

    @Test func `no served model event when chunks omit model`() async throws {
        ServedModelURLProtocol.reset(
            "data: {\"id\":\"1\",\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\n"
                + "data: [DONE]\n\n"
        )
        let provider = try makeProvider()

        var servedModelEvents = 0
        for try await event in provider.stream(
            model: "requested-model", messages: [], tools: [], options: StreamOptions()
        ) {
            if case .servedModel = event {
                servedModelEvents += 1
            }
        }

        #expect(servedModelEvents == 0)
    }
}

// MARK: - Agent-level format re-detection

/// Yields `.servedModel` on the first stream, then always requests tools;
/// records the `thinkingEnabled` option of every stream call.
final class ServedModelFlipProvider: Provider, @unchecked Sendable {
    let name = "served-flip"
    let modelID = "gemma-3-12b"

    private let lock = NSLock()
    private var calls = 0
    private(set) var thinkingEnabledPerCall: [Bool] = []

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        let callIndex = lock.withLock {
            calls += 1
            thinkingEnabledPerCall.append(options.thinkingEnabled)
            return calls
        }
        return AsyncThrowingStream { continuation in
            continuation.yield(.start)
            if callIndex == 1 {
                continuation.yield(.servedModel("z.AI/glm-4.7-flash"))
            }
            continuation.yield(.toolCallStart(id: "call_1", name: "read"))
            continuation.yield(.toolCallDelta(delta: "{}"))
            continuation.yield(.toolCallEnd)
            continuation.yield(.done(finishReason: .toolCalls))
            continuation.finish()
        }
    }
}

struct ServedModelAgentTests {
    @Test func `agent re-detects format config from served model`() async throws {
        let provider = ServedModelFlipProvider()
        let tool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads files")
        ) { _ in "content" }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [tool]),
            config: AgentConfig(maxToolIterations: 2)
        )

        for try await _ in agent.run(input: "hello") {}

        let captured = provider.thinkingEnabledPerCall
        #expect(captured.count >= 2, "Turn 2 must run after the served-model flip")
        let requestedFormat = ModelFormatConfig.detect(for: "gemma-3-12b")
        let servedFormat = ModelFormatConfig.detect(for: "z.AI/glm-4.7-flash")
        #expect(captured[0] == requestedFormat.requiresReasoningContent)
        #expect(
            captured[1] == servedFormat.requiresReasoningContent,
            "Turn 2 must use the served model's format config"
        )
        #expect(servedFormat.requiresReasoningContent != requestedFormat.requiresReasoningContent)
    }
}

// MARK: - Proxy prefix stripping must not trigger re-detection

struct ServedModelIdentityTests {
    @Test func `prefix stripped served model is same identity`() {
        #expect(isSameModelIdentity("minimax-m3", requested: "OpenCode Go/minimax-m3"))
        #expect(isSameModelIdentity("minimax-m3", requested: "Openrouter/minimax/minimax-m3"))
        #expect(isSameModelIdentity("GLM-4.7-Flash-MLX-6bit", requested: "lmstudio-community/GLM-4.7-Flash-MLX-6bit"))
    }

    @Test func `different model is different identity`() {
        #expect(!isSameModelIdentity("z.AI/glm-4.7-flash", requested: "gemma-3-12b"))
        #expect(!isSameModelIdentity("minimax-m3", requested: "minimax-m2"))
    }

    @Test func `case insensitive equality is same identity`() {
        #expect(isSameModelIdentity("MiniMax-M3", requested: "minimax-m3"))
    }
}
