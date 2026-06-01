import Foundation
import PIChat

final class ProbeProvider: Provider {
    let name = "probe"
    let api = "probe"
    let modelID = "probe-model"
    private let onStream: @Sendable ([ToolDefinition]) -> Void

    init(onStream: @escaping @Sendable ([ToolDefinition]) -> Void) {
        self.onStream = onStream
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        onStream(tools)
        return AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}

func runProbe() async {
    let seen = Locked<[String]>([])
    let provider = ProbeProvider { tools in
        Task {
            await seen.set(tools.map(\ .name))
        }
    }
    let agent = Agent(
        provider: provider,
        tools: ToolRegistry(tools: [
            ReadTool(),
            CustomTool(definition: ToolDefinition(
                name: "vikunja__list_projects",
                description: "List all Vikunja projects"
            )) { _ in "[]" },
            CustomTool(definition: ToolDefinition(
                name: "vikunja__count_tasks",
                description: "Count Vikunja tasks using a filter"
            )) { _ in "0" },
            CustomTool(definition: ToolDefinition(
                name: "mattermost__search_posts",
                description: "Search Mattermost posts"
            )) { _ in "[]" }
        ])
    )

    do {
        for try await _ in agent.run(input: "Use vikunja mcp to determine how many projects we're currently tracking.") {}
    } catch {
        fputs("probe failed: \(error)\n", stderr)
        exit(1)
    }
    let tools = await seen.value
    print(tools.joined(separator: ","))
}

actor Locked<Value> {
    private var storage: Value

    init(_ value: Value) {
        storage = value
    }

    func set(_ value: Value) {
        storage = value
    }

    var value: Value { storage }
}

@main
struct Runner {
    static func main() async {
        await runProbe()
    }
}
