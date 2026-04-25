import Foundation
import PIChat

let provider = MLXProvider(
    baseURL: URL(string: CommandLine.arguments.count > 1
        ? CommandLine.arguments[1] : "http://127.0.0.1:5801")!,
    modelName: "mlx-community/Qwen3.6-27B-8bit"
)

let tools: [any Tool] = [ReadTool(), WriteTool(), EditTool(), ZshTool()]
let service = AgentService(
    provider: provider,
    toolRegistry: ToolRegistry(tools: tools)
)

print("PIChatCLI — Type your message (Ctrl+D to exit)")
print("Server: \(provider.baseURL.absoluteString)")
print("Model: \(provider.modelName)")
print()

var messages: [ChatMessage] = []

while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty else { continue }

    messages.append(ChatMessage(role: "user", content: line))

    let request = ChatCompletionRequest(
        model: provider.modelName,
        messages: messages,
        maxTokens: 8192,
        temperature: 0.7
    )

    var fullContent = ""
    do {
        for try await chunk in service.stream(request) {
            if let reasoning = chunk.deltaReasoning {
                print("[thinking] \(reasoning)", terminator: "")
            }
            if let content = chunk.deltaContent {
                fullContent += content
                print(content, terminator: "")
            }
            if let toolCalls = chunk.toolCalls {
                for call in toolCalls {
                    print("\n[\(call.name)]")
                }
            }
        }
        print()
        messages.append(ChatMessage(role: "assistant", content: fullContent))
    } catch {
        print("\nError: \(error.localizedDescription)")
    }
}
