import Foundation
@testable import PiChat
import Testing

struct OpenAIRequestBodyTests {
    @Test
    func `request body omits reasoning for unsupported provider route`() throws {
        let body = OpenAIRequestBody(
            model: "Nvidia/minimaxai/minimax-m3",
            messages: [Message(role: .user, content: [.text(TextContent(text: "Hi"))])],
            tools: [],
            options: StreamOptions(thinkingEnabled: true),
            visionDisabledModels: []
        )

        let object = try encodedJSONObject(body)
        #expect(object["include_reasoning"] == nil)
    }

    @Test
    func `request body forces reasoning for required reasoning model`() throws {
        let body = OpenAIRequestBody(
            model: "mlx-community/Qwen3.8-27B-4bit",
            messages: [Message(role: .user, content: [.text(TextContent(text: "Hi"))])],
            tools: [],
            options: StreamOptions(thinkingEnabled: false),
            visionDisabledModels: []
        )

        let object = try encodedJSONObject(body)
        #expect(object["include_reasoning"] as? Bool == true)
    }

    @Test
    func `request body includes reasoning when thinking enabled for supporting model`() throws {
        let body = OpenAIRequestBody(
            model: "phi-4",
            messages: [Message(role: .user, content: [.text(TextContent(text: "Hi"))])],
            tools: [],
            options: StreamOptions(thinkingEnabled: true),
            visionDisabledModels: []
        )

        let object = try encodedJSONObject(body)
        #expect(object["include_reasoning"] as? Bool == true)
    }

    @Test
    func `finish reason parses open AI raw values`() {
        #expect(FinishReason(openAIRawValue: "stop") == .stop)
        #expect(FinishReason(openAIRawValue: "length") == .length)
        #expect(FinishReason(openAIRawValue: "tool_calls") == .toolCalls)
        #expect(FinishReason(openAIRawValue: "content_filter") == .contentFilter)
        #expect(FinishReason(openAIRawValue: "error") == .error)
        #expect(FinishReason(openAIRawValue: "unknown") == .stop)
    }

    private func encodedJSONObject(_ body: OpenAIRequestBody) throws -> [String: Any] {
        let data = try JSONEncoder().encode(body)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
