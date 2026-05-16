import Foundation
@testable import PIChat
import Testing

struct ToolCallStrategyTests {
    @Test
    func nativeStrategyReturnsEmptyPrompt() {
        let s = NativeToolCallStrategy()
        let tools = [ToolDefinition(name: "read", description: "Read a file")]
        #expect(s.buildToolPrompt(tools: tools).isEmpty)
    }

    @Test
    func nativeStrategyDetectsStructuredCalls() {
        let s = NativeToolCallStrategy()
        let chunk = ChatStreamChunk(toolCalls: [
            ToolCall(id: "1", name: "read", argumentsJSON: "{}")
        ])
        #expect(s.detectNative(from: chunk).count == 1)
        #expect(s.detectNative(from: ChatStreamChunk()).isEmpty)
    }

    @Test
    func nativeStrategyFallsBackToTextParsing() {
        let s = NativeToolCallStrategy()
        let text = "<tool>{\"name\":\"read\",\"filePath\":\"/x\"}</tool>"
        #expect(s.detectText(from: text).count == 1)
        #expect(s.stripMarkup(from: "before <tool>x</tool> after") == "before  after")
    }

    @Test
    func xmlStrategyProducesPrompt() {
        let s = XMLToolCallStrategy()
        let tools = [
            ToolDefinition(name: "read", description: "Read a file"),
            ToolDefinition(name: "zsh", description: "Run command")
        ]
        let prompt = s.buildToolPrompt(tools: tools)
        #expect(prompt.contains("read"))
        #expect(prompt.contains("zsh"))
        #expect(prompt.contains("<tool>"))
    }

    @Test
    func xmlStrategyDetectsNative() {
        let s = XMLToolCallStrategy()
        let chunk = ChatStreamChunk(toolCalls: [ToolCall(id: "x", name: "echo", argumentsJSON: "{}")])
        #expect(s.detectNative(from: chunk).count == 1)
    }

    @Test
    func xmlStrategyParsesText() {
        let s = XMLToolCallStrategy()
        let text = "Let me check\n<tool>{\"name\":\"read\",\"filePath\":\"/x\"}</tool>"
        let calls = s.detectText(from: text)
        #expect(calls.count == 1)
        #expect(calls[0].name == "read")
    }

    @Test
    func xmlStrategyStripsMarkup() {
        let s = XMLToolCallStrategy()
        let text = "Before <tool>{\"name\":\"x\"}</tool> After"
        let stripped = s.stripMarkup(from: text)
        #expect(!stripped.contains("<tool>"))
        #expect(stripped.contains("Before"))
        #expect(stripped.contains("After"))
    }

    @Test
    func glmStrategyProducesPrompt() {
        let s = GLMToolCallStrategy()
        let tools = [ToolDefinition(name: "zsh", description: "Run command")]
        let prompt = s.buildToolPrompt(tools: tools)
        #expect(prompt.contains("zsh"))
        #expect(prompt.contains("<|function_call|>"))
    }

    @Test
    func glmStrategyParsesFunctionCallFormat() {
        let s = GLMToolCallStrategy()
        let text = "<|function_call|>{\"name\":\"read\",\"filePath\":\"/x\"}<|/function_call|>"
        let calls = s.detectText(from: text)
        #expect(calls.count == 1)
        #expect(calls[0].name == "read")
    }

    @Test
    func modelFormatConfigMapsStrategies() {
        let phi = ModelFormatConfig.detect(for: "lmstudio-community/Phi-4-mini-reasoning-MLX-4bit")
        #expect(phi.supportsReasoningContent)
        #expect(phi.toolCallStrategy is NativeToolCallStrategy)

        let glm = ModelFormatConfig.detect(for: "lmstudio-community/GLM-4.7-Flash-MLX-6bit")
        #expect(glm.supportsReasoningContent)
        #expect(glm.toolCallStrategy is NativeToolCallStrategy)

        let qwen = ModelFormatConfig.detect(for: "mlx-community/Qwen3.6-27B-8bit")
        #expect(qwen.supportsReasoningContent) // Qwen3.x confirmed to emit reasoning_content
        #expect(qwen.toolCallStrategy is NativeToolCallStrategy)
    }

    @Test
    func agentServiceAcceptsCustomStrategy() throws {
        let provider = try MLXProvider(baseURL: #require(URL(string: "http://127.0.0.1:5801")))
        let tools = ToolRegistry(tools: [ReadTool()])
        let native = AgentService(provider: provider, toolRegistry: tools, strategy: NativeToolCallStrategy())
        let xml = AgentService(provider: provider, toolRegistry: tools, strategy: XMLToolCallStrategy())
        #expect(native.strategy is NativeToolCallStrategy)
        #expect(xml.strategy is XMLToolCallStrategy)
    }
}
