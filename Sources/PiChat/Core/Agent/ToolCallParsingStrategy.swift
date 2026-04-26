import Foundation

public protocol ToolCallParsingStrategy: Sendable {
    func buildToolPrompt(tools: [ToolDefinition]) -> String
    func detectNative(from chunk: ChatStreamChunk) -> [ToolCall]
    func detectText(from text: String) -> [ToolCall]
    func stripMarkup(from text: String) -> String
}

public struct NativeToolCallStrategy: ToolCallParsingStrategy {
    public init() {}

    public func buildToolPrompt(tools: [ToolDefinition]) -> String {
        ""
    }

    public func detectNative(from chunk: ChatStreamChunk) -> [ToolCall] {
        chunk.toolCalls ?? []
    }

    public func detectText(from text: String) -> [ToolCall] {
        ToolCallParser.extract(from: text)
    }

    public func stripMarkup(from text: String) -> String {
        ToolCallParser.stripToolCalls(from: text)
    }
}

public struct XMLToolCallStrategy: ToolCallParsingStrategy {
    public init() {}

    public func buildToolPrompt(tools: [ToolDefinition]) -> String {
        guard !tools.isEmpty else { return "" }
        var prompt = "\n## Tools\n"
        for tool in tools {
            prompt += "- \(tool.name): \(tool.description)\n"
        }
        prompt += """
        \nTo call a tool, respond with ONLY this line:
        <tool>{"name":"zsh","arguments":{"command":"ls"}}</tool>
        No other text. Just the tool call.
        """
        return prompt
    }

    public func detectNative(from chunk: ChatStreamChunk) -> [ToolCall] {
        chunk.toolCalls ?? []
    }

    public func detectText(from text: String) -> [ToolCall] {
        ToolCallParser.extract(from: text)
    }

    public func stripMarkup(from text: String) -> String {
        ToolCallParser.stripToolCalls(from: text)
    }
}

public struct GLMToolCallStrategy: ToolCallParsingStrategy {
    public init() {}

    public func buildToolPrompt(tools: [ToolDefinition]) -> String {
        guard !tools.isEmpty else { return "" }
        var prompt = "\n## Tools\n"
        for tool in tools {
            prompt += "- \(tool.name): \(tool.description)\n"
        }
        prompt += """
        \nTo call a tool, respond with ONLY:
        <|function_call|>{"name":"zsh","arguments":{"command":"ls"}}<|/function_call|>
        No other text.
        """
        return prompt
    }

    public func detectNative(from chunk: ChatStreamChunk) -> [ToolCall] {
        chunk.toolCalls ?? []
    }

    public func detectText(from text: String) -> [ToolCall] {
        ToolCallParser.extract(from: text)
    }

    public func stripMarkup(from text: String) -> String {
        ToolCallParser.stripToolCalls(from: text)
    }
}
