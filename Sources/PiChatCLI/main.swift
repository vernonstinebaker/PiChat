import Foundation
import PiChat

let baseURL = CommandLine.arguments.count > 1
    ? (URL(string: CommandLine.arguments[1]) ?? PiChatDefaults.localBaseURL)
    : PiChatDefaults.localBaseURL
let cliModel = CommandLine.arguments.count > 2
    ? CommandLine.arguments[2] : "mlx-community/Qwen3.6-27B-4bit"

let provider = OpenAIProvider(
    name: "Local",
    modelID: cliModel,
    baseURL: baseURL,
    authToken: nil
)

let tools: [any Tool] = [ReadTool(), GrepTool(), WriteTool(), EditTool(), ShellTool()]
let agent = Agent(
    provider: provider,
    tools: ToolRegistry(tools: tools)
)

func printAssistantDelta(_ message: Message, accumulator: inout MessageSnapshotDeltaAccumulator) {
    let delta = accumulator.delta(for: message)
    if !delta.text.isEmpty {
        print(delta.text, terminator: "")
    }
    if !delta.thinking.isEmpty {
        print("[thinking] \(delta.thinking)", terminator: "")
    }
}

@MainActor
func printMessageEvent(_ event: AgentEvent, accumulator: inout MessageSnapshotDeltaAccumulator) {
    switch event {
    case let .messageStart(msg) where msg.role == .assistant:
        print()
        accumulator.reset(for: msg.id)
        printAssistantDelta(msg, accumulator: &accumulator)
    case let .messageUpdate(msg) where msg.role == .assistant:
        printAssistantDelta(msg, accumulator: &accumulator)
    case let .messageEnd(msg) where msg.role == .assistant:
        printAssistantDelta(msg, accumulator: &accumulator)
        accumulator.remove(for: msg.id)
        print()
    default:
        break
    }
}

@MainActor
func printToolEvent(_ event: AgentEvent) {
    switch event {
    case let .toolExecutionStart(_, toolName):
        print("\n[\(toolName)...]", terminator: "")
    case let .toolProgress(_, toolName, partialOutput):
        print("\n[\(toolName)] \(partialOutput)", terminator: "")
    case let .toolExecutionEnd(_, toolName, result):
        switch result {
        case .success: print(" ✓")
        case let .failure(error): print(" ✗ \(toolName): \(error.localizedDescription)")
        }
    default:
        break
    }
}

@MainActor
func printEvent(
    _ event: AgentEvent,
    accumulator: inout MessageSnapshotDeltaAccumulator,
    lastUsage: inout ChatUsage?
) {
    switch event {
    case .messageStart, .messageUpdate, .messageEnd:
        printMessageEvent(event, accumulator: &accumulator)
    case .toolExecutionStart, .toolProgress, .toolExecutionEnd:
        printToolEvent(event)
    case let .usageUpdate(usage):
        lastUsage = usage
    case .agentEnd:
        if let usage = lastUsage {
            print(
                "[usage prompt=\(usage.promptTokens) cached=\(usage.cachedTokens) completion=\(usage.completionTokens) schemas=\(usage.toolSchemaCount)]"
            )
        }
    case let .error(message):
        print("\nError: \(message)")
    case let .contextWindowLearned(limit):
        print("[context window learned: \(limit) tokens]")
    case let .runEnd(outcome) where outcome.kind != .completed:
        print("[run \(outcome.kind.rawValue) prompt=\(outcome.promptTokens)]")
    case .agentStart, .turnStart, .turnEnd, .messagesReplaced, .loopObservation, .runEnd:
        break
    }
}

@MainActor
func runInteractiveLoop() async {
    while let line = readLine(strippingNewline: true) {
        guard !line.isEmpty else { continue }

        if line.lowercased() == "/compress" {
            await print(agent.compactNow() ? "[history compacted]" : "[nothing to compact]")
            continue
        }

        do {
            var lastUsage: ChatUsage?
            var outputAccumulator = MessageSnapshotDeltaAccumulator()
            for try await event in agent.run(input: line) {
                printEvent(event, accumulator: &outputAccumulator, lastUsage: &lastUsage)
            }
        } catch {
            print("\nError: \(error.localizedDescription)")
        }
    }
    exit(EXIT_SUCCESS)
}

print("PiChatCLI — Type your message (Ctrl+D to exit)")
print("Server: \(baseURL.absoluteString), model: \(cliModel)")
print()

// Run the interactive loop on MainActor since Agent is an actor
Task { @MainActor in
    await runInteractiveLoop()
}

RunLoop.main.run()
