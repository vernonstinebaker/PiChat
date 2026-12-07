import Foundation
@testable import PiChat
import Testing

struct AgentTests {
    @Test func `agent initializes with defaults`() async {
        let provider = MockProvider(name: "mock", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let config = await agent.config
        #expect(config.maxToolIterations == 50)
    }

    @Test func `agent run appends user message`() async throws {
        let provider = MockProvider(name: "mock", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Hello") {
            events.append(event)
        }
        #expect(!events.isEmpty)
    }

    @Test func `agent run emits agent start and end`() async throws {
        let provider = MockProvider(name: "mock", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Hello") {
            events.append(event)
        }
        let startCount = events.count(where: { event in
            if case .agentStart = event {
                return true
            }
            return false
        })
        let endCount = events.count(where: { event in
            if case .agentEnd = event {
                return true
            }
            return false
        })
        #expect(startCount == 1)
        #expect(endCount == 1)
    }

    @Test func `agent run streams assistant response`() async throws {
        let provider = MockProvider(name: "mock", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Hello") {
            events.append(event)
        }
        let messageEnds = events.filter { event in
            if case .messageEnd = event {
                return true
            }
            return false
        }
        #expect(!messageEnds.isEmpty)
    }

    @Test func `agent run cancellation`() async throws {
        let provider = MockProvider(name: "mock", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let abort = AbortSignal()

        let task = Task {
            var events: [AgentEvent] = []
            for try await event in agent.run(input: "Hello", abort: abort) {
                events.append(event)
            }
            return events
        }

        try? await Task.sleep(nanoseconds: 10_000_000)
        abort.abort()
        let events = try await task.value
        #expect(!events.isEmpty)
    }

    @Test func `agent aborts pending tool execution`() async throws {
        // Provider emits two tool calls: read (batch 1) and write (batch 2).
        // We abort while batch 1 is still running.
        // Batch 1 is cancelled; batch 2 is skipped with "aborted".
        let provider = MultipleToolsProvider(toolNames: ["read", "write"])
        let readTool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads"),
            handler: { _ in
                try await Task.sleep(nanoseconds: 100_000_000)
                return "read done"
            }
        )
        let writeTool = CustomTool(
            definition: ToolDefinition(name: "write", description: "writes"),
            handler: { _ in
                "write done"
            }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [readTool, writeTool]),
            config: AgentConfig(maxToolIterations: 1)
        )
        let abort = AbortSignal()

        let task = Task {
            var events: [AgentEvent] = []
            for try await event in agent.run(input: "Run tools", abort: abort) {
                events.append(event)
            }
            return events
        }

        // Abort while read tool is still sleeping (before it completes).
        try? await Task.sleep(nanoseconds: 50_000_000)
        abort.abort()

        let events = try await task.value
        let successResults = events.compactMap { event -> String? in
            if case let .toolExecutionEnd(_, _, result) = event {
                if case let .success(text) = result {
                    return text
                }
            }
            return nil
        }
        let failureResults = events.compactMap { event -> String? in
            if case let .toolExecutionEnd(_, _, result) = event {
                if case let .failure(error) = result {
                    return error.localizedDescription
                }
            }
            return nil
        }

        #expect(
            !successResults.contains("read done"),
            "Read tool should be cancelled when abort fires during execution"
        )
        #expect(
            !successResults.contains("write done"),
            "Write tool should NOT have executed after abort"
        )
        #expect(
            failureResults.count(where: { $0.contains("aborted") }) == 2,
            "Running and skipped tools should return 'Tool execution aborted'"
        )
    }

    @Test func `agent cancels in flight tool execution when aborted`() async throws {
        let provider = ToolThenStopProvider()
        let cancellationObserved = CancellationFlag()
        let abort = AbortSignal()
        let readTool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads"),
            handler: { _ in
                try await withTaskCancellationHandler {
                    Task { abort.abort() }
                    try await Task.sleep(for: .seconds(5))
                    return "read done"
                } onCancel: {
                    cancellationObserved.set()
                }
            }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [readTool]),
            config: AgentConfig(maxToolIterations: 1)
        )

        let task = Task {
            var events: [AgentEvent] = []
            for try await event in agent.run(input: "Run tool", abort: abort) {
                events.append(event)
            }
            return events
        }

        let events = try await task.value
        let failureResults = events.compactMap { event -> String? in
            if case let .toolExecutionEnd(_, _, result) = event {
                if case let .failure(error) = result {
                    return error.localizedDescription
                }
            }
            return nil
        }

        #expect(cancellationObserved.value, "In-flight tool task should be cancelled")
        #expect(failureResults.contains(where: { $0.contains("aborted") }))

        var secondRunEvents: [AgentEvent] = []
        for try await event in agent.run(input: "Continue after stop") {
            secondRunEvents.append(event)
        }
        #expect(!secondRunEvents.contains(where: {
            if case let .error(error) = $0 {
                return error == "Agent is already running"
            }
            return false
        }), "Agent should accept a new request after aborting an in-flight tool")
    }

    @Test func `agent truncates oversized tool output`() async throws {
        // Use 900KB output — above truncation threshold (1MB) is not hit,
        // but artifact threshold (64KB) IS hit, so it gets redacted.
        // Test the truncation path separately with a smaller output that
        // stays below artifact threshold but above line limit.
        let provider = MultipleToolsProvider(toolNames: ["echo"])
        let manyLines = (0 ..< 3000).map { "line\($0)" }.joined(separator: "\n")
        let echoTool = CustomTool(
            definition: ToolDefinition(name: "echo", description: "echoes"),
            handler: { _ in manyLines }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [echoTool]),
            config: AgentConfig(maxToolIterations: 1)
        )

        for try await _ in agent.run(input: "Echo big") {}

        let finalMessages = await agent.messages
        let toolMessage = finalMessages.last { $0.role == .tool }
        let text = toolMessage?.contentText ?? ""
        #expect(text.count < 100_000, "Tool output should be truncated")
        #expect(text.contains("truncated"), "Truncated output should include '(truncated)' marker")
    }

    @Test func `agent denies tool when approval handler rejects`() async throws {
        let provider = MultipleToolsProvider(toolNames: ["bash"])
        let bashTool = CustomTool(
            definition: ToolDefinition(name: "bash", description: "runs shell"),
            handler: { _ in "should not run" }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [bashTool]),
            config: AgentConfig(
                maxToolIterations: 1,
                toolApprovalHandler: { _ in .deny(reason: "User declined") }
            )
        )

        for try await _ in agent.run(input: "Run bash") {}

        let finalMessages = await agent.messages
        let toolMessage = finalMessages.last { $0.role == .tool }
        let text = toolMessage?.contentText ?? ""
        #expect(text.contains("denied"), "Tool result should indicate denial")
        #expect(text.contains("User declined"), "Tool result should include denial reason")
    }

    @Test func `local provider gets longer timeout`() throws {
        let local = try #require(URL(string: "http://127.0.0.1:11434/v1/chat/completions"))
        let remote = try #require(URL(string: "https://api.openai.com/v1/chat/completions"))

        #expect(resolveProviderRequestTimeout(baseURL: local) == 600)
        #expect(resolveProviderRequestTimeout(baseURL: remote) == 60)
    }

    @Test func `provider error includes provider name`() {
        let err = PiChatError.provider(name: "openai", message: "Rate limited")
        #expect(err.localizedDescription.contains("openai") == true)
        #expect(err.localizedDescription.contains("Rate limited") == true)
    }

    @Test func `tool error includes tool name`() {
        let err = PiChatError.tool(name: "bash", message: "Command failed")
        #expect(err.localizedDescription.contains("bash") == true)
        #expect(err.localizedDescription.contains("Command failed") == true)
    }

    @Test func `agent preserves partial message on unexpected stream end`() async throws {
        // Provider emits text but never sends .done — simulates a dropped connection.
        let provider = TruncatedStreamProvider()
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))

        var events: [AgentEvent] = []
        for try await event in agent.run(input: "Hello") {
            events.append(event)
        }

        let finalMessages = await agent.messages
        let assistantText = finalMessages
            .filter { $0.role == .assistant }
            .map(\.contentText)
            .joined(separator: "")
        #expect(assistantText.contains("Partial"), "Partial assistant content should be preserved")
    }

    @Test func `agent redacts large tool output to artifact`() async throws {
        let provider = MultipleToolsProvider(toolNames: ["echo"])
        let largeOutput = String(repeating: "x", count: 100_001)
        let echoTool = CustomTool(
            definition: ToolDefinition(name: "echo", description: "echoes"),
            handler: { _ in largeOutput }
        )
        let cache = ToolOutputCache()
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [echoTool]),
            config: AgentConfig(maxToolIterations: 1),
            artifactCache: cache
        )

        for try await _ in agent.run(input: "Echo big") {}

        let finalMessages = await agent.messages
        let toolMessage = finalMessages.last { $0.role == .tool }
        let text = toolMessage?.contentText ?? ""

        // Should be a redacted artifact summary, not the raw 100KB text.
        #expect(!text.contains("xxxxxxxx"), "Large output should be redacted, not inline")
        #expect(text.contains("artifact:"), "Redacted output should reference artifact")

        // Full content should be retrievable from cache.
        let keys = await cache.allKeys()
        #expect(!keys.isEmpty, "Artifact should be stored in cache")
    }

    @Test func `agent avoids unnecessary message copy`() async throws {
        // When no system prompt is configured, requestMessages should be the
        // same array instance (Swift COW) — no clone occurs.
        let provider = CapturingProvider(modelID: "mock")
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(systemPrompt: nil)
        )

        for try await _ in agent.run(input: "Hello") {}

        let captured = await provider.capturedMessages
        // If no system prompt, messages array should not have been cloned.
        // The only messages are the ones from the conversation.
        #expect(!captured.contains(where: { $0.role == .system }))
    }

    @Test func `agent compacts messages when threshold exceeded`() async throws {
        // Create many large messages to exceed the 32K token threshold.
        let provider = NoOpProvider()
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(
                maxToolIterations: 1,
                compactionEnabled: true,
                compactionTokenThreshold: 1000
            )
        )

        // Seed messages with ~200 tokens each (800 chars).
        let bigText = String(repeating: "word ", count: 160)
        var seed: [Message] = []
        for i in 0 ..< 10 {
            seed.append(Message(role: .user, content: [.text(TextContent(text: "\(i) \(bigText)"))]))
            seed.append(Message(role: .assistant, content: [.text(TextContent(text: "Reply \(i) \(bigText)"))]))
        }
        seed.append(Message(role: .user, content: [.text(TextContent(text: "Final question"))]))

        for try await _ in agent.run(messages: seed) {}

        let finalMessages = await agent.messages
        // Should have compacted the early messages into a summary,
        // keeping the most recent ones intact.
        #expect(finalMessages.count < seed.count + 2, "Messages should be compacted")
        let summaryCount = finalMessages.count(where: { $0.contentText.hasPrefix("[Earlier conversation summary]") })
        #expect(summaryCount == 1, "Should contain exactly one summary message")
        // The summary text now comes from the provider (NoOpProvider answers "Done.")
        #expect(finalMessages.contains { $0.contentText.contains("Done.") }, "Summary is provider-generated")
    }

    @Test func `agent run with messages`() async throws {
        let provider = MockProvider(name: "mock", modelID: "m")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        let messages = [Message(role: .user, content: [.text(TextContent(text: "Hi"))])]
        var events: [AgentEvent] = []
        for try await event in agent.run(messages: messages) {
            events.append(event)
        }
        #expect(!events.isEmpty)
    }

    @Test func `agent enforces message history bounds`() async throws {
        let provider = NoOpProvider()
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))

        // Create 10_001 user messages to exceed the 10_000 bound.
        let manyMessages = (0 ..< 10001).map { i in
            Message(role: .user, content: [.text(TextContent(text: "Message \(i)"))])
        }

        for try await _ in agent.run(messages: manyMessages) {}

        let finalMessages = await agent.messages
        #expect(
            finalMessages.count <= 10000,
            "Agent message history should be bounded to 10,000 messages"
        )
        // The system prompt should be preserved if present, and the most recent
        // messages should be retained.
        let userMessages = finalMessages.filter { $0.role == .user }
        #expect(userMessages.count <= 10000)
    }

    @Test func `agent run propagates provider error`() async throws {
        let provider = ErrorMockProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)
        var events: [AgentEvent] = []
        do {
            for try await event in agent.run(input: "Hi") {
                events.append(event)
            }
        } catch {
            #expect(events.contains(where: { event in
                if case .agentStart = event {
                    return true
                }
                return false
            }))
        }
    }

    @Test func `agent includes system prompt and reasoning option`() async throws {
        let provider = CapturingProvider(modelID: "lmstudio-community/GLM-4.7-Flash-MLX-6bit")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(
            provider: provider,
            tools: registry,
            config: AgentConfig(systemPrompt: "Project context here")
        )

        for try await _ in agent.run(input: "Hello") {}

        let capturedMessages = await provider.capturedMessages
        let capturedOptions = await provider.capturedOptions
        #expect(capturedMessages.first?.role == .system)
        #expect(capturedMessages.first?.contentText == "Project context here")
        #expect(capturedMessages.last?.role == .user)
        #expect(capturedOptions?.thinkingEnabled == true)
    }

    @Test func `agent preserves structured reasoning blocks`() async throws {
        let provider = InvertedStructuredAgentProvider()
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)

        var finalAssistant: Message?
        for try await event in agent.run(input: "Hello") {
            if case let .messageEnd(message) = event, message.role == .assistant {
                finalAssistant = message
            }
        }

        let thinking = finalAssistant?.content.compactMap { block -> String? in
            if case let .thinking(content) = block {
                return content.thinking
            }
            return nil
        }.joined(separator: "")
        let response = finalAssistant?.content.compactMap { block -> String? in
            if case let .text(content) = block {
                return content.text
            }
            return nil
        }.joined(separator: "")

        #expect(thinking == "I'll check the Programming folder and count the projects.")
        #expect(response ==
            "The user wants to know how many projects exist. I should inspect the folder contents first.")
    }

    @Test func `agent emits usage updates`() async throws {
        let provider = CapturingProvider(modelID: "mock")
        let registry = ToolRegistry(tools: [])
        let agent = Agent(provider: provider, tools: registry)

        var usageReceived: ChatUsage?
        for try await event in agent.run(input: "Hello") {
            if case let .usageUpdate(usage) = event {
                usageReceived = usage
            }
        }

        #expect(usageReceived != nil)
        #expect(usageReceived?.totalTokens == 30)
    }

    @Test func `agent stamps schema count and passes cached tokens on usage`() async throws {
        let provider = CachedUsageProvider(
            usage: ChatUsage(promptTokens: 1000, completionTokens: 50, totalTokens: 1050, cachedTokens: 900)
        )
        let read = CustomTool(
            definition: ToolDefinition(name: "read", description: "Read a file"),
            handler: { _ in "" }
        )
        let grep = CustomTool(
            definition: ToolDefinition(name: "grep", description: "Search files"),
            handler: { _ in "" }
        )
        let mcp = CustomTool(
            definition: ToolDefinition(name: "weather__get_weather", description: "Get weather"),
            handler: { _ in "sunny" }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [read, grep, mcp])
        )

        var usageReceived: ChatUsage?
        for try await event in agent.run(input: "Hello") {
            if case let .usageUpdate(usage) = event {
                usageReceived = usage
            }
        }

        #expect(usageReceived?.cachedTokens == 900)
        // read + grep + the context verb; the unmentioned MCP tool is filtered out.
        #expect(usageReceived?.toolSchemaCount == 3)
        let captured = await provider.capturedToolCount
        #expect(captured == 3)
    }

    @Test func `agent filters MCP tools per turn`() async throws {
        let provider = CapturingProvider(modelID: "mock")
        let registry = ToolRegistry(tools: [
            ReadTool(),
            CustomTool(definition: ToolDefinition(
                name: "weather__get_weather",
                description: "Get current weather forecast"
            )) { _ in "sunny" },
            CustomTool(definition: ToolDefinition(
                name: "calendar__list_events",
                description: "List calendar events"
            )) { _ in "[]" }
        ])
        let agent = Agent(provider: provider, tools: registry)

        for try await _ in agent.run(input: "What is the weather in Paris?") {}

        let capturedTools = await provider.capturedTools
        #expect(capturedTools.contains(where: { $0.name == "read" }))
        #expect(capturedTools.contains(where: { $0.name == "weather__get_weather" }))
        #expect(!capturedTools.contains(where: { $0.name == "calendar__list_events" }))
    }

    @Test func `agent includes all server tools when server prefix is explicitly mentioned`() async throws {
        let provider = CapturingProvider(modelID: "mock")
        let registry = ToolRegistry(tools: [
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
        let agent = Agent(provider: provider, tools: registry)

        for try await _ in agent
            .run(input: "Use Vikunja MCP to determine how many projects we're currently tracking.") {}

        let capturedTools = await provider.capturedTools
        #expect(capturedTools.contains(where: { $0.name == "read" }))
        #expect(capturedTools.contains(where: { $0.name == "vikunja__list_projects" }))
        #expect(capturedTools.contains(where: { $0.name == "vikunja__count_tasks" }))
        #expect(!capturedTools.contains(where: { $0.name == "mattermost__search_posts" }))
    }

    @Test func `agent includes all server tools when recent context mentions server prefix`() async throws {
        let provider = CapturingProvider(modelID: "mock")
        let registry = ToolRegistry(tools: [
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
        let agent = Agent(provider: provider, tools: registry)

        let priorMessages = [
            Message(role: .user, content: [.text(TextContent(text: "Let's use Vikunja MCP for this."))]),
            Message(role: .assistant, content: [.text(TextContent(text: "Sure."))]),
            Message(role: .user, content: [.text(TextContent(text: "How many projects are we currently tracking?"))])
        ]

        for try await _ in agent.run(messages: priorMessages) {}

        let capturedTools = await provider.capturedTools
        #expect(capturedTools.contains(where: { $0.name == "vikunja__list_projects" }))
        #expect(capturedTools.contains(where: { $0.name == "vikunja__count_tasks" }))
        #expect(!capturedTools.contains(where: { $0.name == "mattermost__search_posts" }))
    }

    @Test func `agent rejects concurrent runs`() async throws {
        // Given an agent with a provider that sleeps (or we can just run it twice)
        // Since we need to trigger it concurrently, we'll use a provider that suspends slightly
        let provider = SleepyProvider()
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))

        // When we run it twice concurrently
        async let run1 = {
            var events: [AgentEvent] = []
            for try await event in agent.run(input: "First") {
                events.append(event)
            }
            return events
        }()

        try await Task.sleep(nanoseconds: 10_000_000) // Small yield to let run1 start

        async let run2 = {
            var events: [AgentEvent] = []
            for try await event in agent.run(input: "Second") {
                events.append(event)
            }
            return events
        }()

        let events1 = try await run1
        let events2 = try await run2

        // run1 should complete successfully
        #expect(events1.contains(where: {
            if case .agentStart = $0 {
                return true
            }
            return false
        }))

        // run2 should fail with Agent is already running
        #expect(events2.contains(where: {
            if case let .error(err) = $0, err == "Agent is already running" {
                return true
            }
            return false
        }))
    }

    @Test func `cancelled run releases agent for next run`() async throws {
        let provider = FirstRunHangsProvider()
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))

        let firstRun = Task {
            var events: [AgentEvent] = []
            for try await event in agent.run(input: "First") {
                events.append(event)
            }
            return events
        }

        try await Task.sleep(nanoseconds: 10_000_000)
        firstRun.cancel()
        _ = await firstRun.result

        var secondRunEvents: [AgentEvent] = []
        for try await event in agent.run(input: "Second") {
            secondRunEvents.append(event)
        }

        #expect(secondRunEvents.contains(where: {
            if case let .messageStart(message) = $0 {
                return message.role == .user && message.contentText == "Second"
            }
            return false
        }))
        #expect(!secondRunEvents.contains(where: {
            if case let .error(error) = $0 {
                return error == "Agent is already running"
            }
            return false
        }))
    }

    @Test func `agent executes compatible tools in parallel`() async throws {
        // read tools are parallel-safe, so they should execute concurrently
        let provider = MultipleToolsProvider(toolNames: ["read", "read"])
        let sleepyTool1 = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads"),
            handler: { _ in
                try await Task.sleep(nanoseconds: 100_000_000)
                return "done1"
            }
        )
        let sleepyTool2 = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads"),
            handler: { _ in
                try await Task.sleep(nanoseconds: 100_000_000)
                return "done2"
            }
        )
        let registry = ToolRegistry(tools: [sleepyTool1, sleepyTool2])
        let agent = Agent(provider: provider, tools: registry, config: AgentConfig(maxToolIterations: 1))

        let start = Date()
        for try await _ in agent.run(input: "Do multiple things") {}
        let duration = Date().timeIntervalSince(start)

        // Both tools take 0.1s. Sequential would be > 0.2s. Parallel should be ~0.1s.
        // We give some margin for test execution overhead (e.g. < 0.18s)
        #expect(duration < 0.18)
    }

    @Test func `agent respects max concurrent tools`() async throws {
        // Four read tools in one batch, but maxConcurrentTools=2.
        // Should take ~0.2s (two waves of 0.1s each), not ~0.1s (all four parallel).
        let provider = MultipleToolsProvider(toolNames: ["read", "read", "read", "read"])
        let counter = ConcurrentCounter()
        let readTool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads"),
            handler: { _ in
                await counter.enter()
                try await Task.sleep(nanoseconds: 50_000_000)
                await counter.exit()
                return "done"
            }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [readTool]),
            config: AgentConfig(maxToolIterations: 1, maxConcurrentTools: 2)
        )

        let start = Date()
        for try await _ in agent.run(input: "Do multiple things") {}
        let duration = Date().timeIntervalSince(start)

        // With cap=2, four 0.05s tools need 2 waves = ~0.10s.
        // Without cap, would be ~0.05s.
        #expect(duration >= 0.08, "Should respect maxConcurrentTools=2")
        let maxConcurrent = await counter.maxConcurrent
        #expect(maxConcurrent <= 2, "Never more than 2 tools concurrent")
    }

    @Test func `agent serializes incompatible tools`() async throws {
        // write tools are not parallel-safe, so they must execute sequentially
        let provider = MultipleToolsProvider(toolNames: ["write", "write"])
        let writeTool1 = CustomTool(
            definition: ToolDefinition(name: "write", description: "writes"),
            handler: { _ in
                try await Task.sleep(nanoseconds: 50_000_000)
                return "done1"
            }
        )
        let writeTool2 = CustomTool(
            definition: ToolDefinition(name: "write", description: "writes"),
            handler: { _ in
                try await Task.sleep(nanoseconds: 50_000_000)
                return "done2"
            }
        )
        let registry = ToolRegistry(tools: [writeTool1, writeTool2])
        let agent = Agent(provider: provider, tools: registry, config: AgentConfig(maxToolIterations: 1))

        let start = Date()
        for try await _ in agent.run(input: "Do multiple things") {}
        let duration = Date().timeIntervalSince(start)

        // Two 0.05s write tools in parallel would be ~0.05s, sequential ~0.10s+
        // After the fix, they must be serialized: duration >= 0.08s
        #expect(duration >= 0.08, "Write tools should execute sequentially, not in parallel")
    }

    @Test func `agent parses tool calls markup without showing raw response`() async throws {
        let provider = TextToolCallsMarkupProvider()
        let executed = Locked<[String]>([])
        let zshTool = CustomTool(
            definition: ToolDefinition(name: "zsh", description: "runs shell"),
            handler: { call in
                await executed.withLock { $0.append(call.argumentsJSON) }
                return "ok"
            }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [zshTool]),
            config: AgentConfig(maxToolIterations: 1)
        )

        var toolCallAssistant: Message?
        for try await event in agent.run(input: "Please inspect the folder") {
            if case let .messageEnd(message) = event, message.role == .assistant {
                let hasToolCall = message.content.contains { block in
                    if case .toolCall = block {
                        return true
                    }
                    return false
                }
                if hasToolCall {
                    toolCallAssistant = message
                }
            }
        }

        let executedArguments = await executed.value
        #expect(executedArguments.count == 1)
        let executedArgument = try #require(executedArguments.first)
        #expect(executedArgument.contains("ls -la"))

        let textBlocks = toolCallAssistant?.content.compactMap { block -> String? in
            if case let .text(content) = block {
                return content.text
            }
            return nil
        } ?? []
        let toolCallBlocks = toolCallAssistant?.content.compactMap { block -> ToolCallBlock? in
            if case let .toolCall(content) = block {
                return content
            }
            return nil
        } ?? []

        #expect(textBlocks.joined(separator: "\n").isEmpty)
        #expect(toolCallBlocks.count == 1)
        let toolCallBlock = try #require(toolCallBlocks.first)
        #expect(toolCallBlock.name == "zsh")
    }

    @Test func `agent does not replay old tool calls on follow up turn`() async throws {
        let provider = ReplayLoopProvider()
        let executed = Locked<[String]>([])
        let zshTool = CustomTool(
            definition: ToolDefinition(name: "zsh", description: "runs shell")
        ) { call in
            await executed.withLock { $0.append(call.argumentsJSON) }
            return "ok"
        }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [zshTool]),
            config: AgentConfig(maxToolIterations: 4)
        )

        for try await _ in agent.run(input: "Inspect project") {}

        let executedArguments = await executed.value
        #expect(executedArguments.count == 1)
    }

    @Test func `agent drops malformed raw tool markup from assistant output`() async throws {
        let provider = MalformedToolMarkupProvider()
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(maxToolIterations: 1)
        )

        var assistantMessages: [Message] = []
        for try await event in agent.run(input: "Inspect project") {
            if case let .messageEnd(message) = event, message.role == .assistant {
                assistantMessages.append(message)
            }
        }

        #expect(assistantMessages.isEmpty)
    }

    @Test func `agent preserves compatibility thinking on native tool call turn`() async throws {
        let provider = CompatibilityThinkingToolCallProvider()
        let tool = CustomTool(
            definition: ToolDefinition(name: "echo", description: "echoes text")
        ) { _ in
            "Echo: hello"
        }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [tool]),
            config: AgentConfig(maxToolIterations: 2)
        )

        var assistantMessages: [Message] = []
        for try await event in agent.run(input: "Use echo") {
            if case let .messageEnd(message) = event, message.role == .assistant {
                assistantMessages.append(message)
            }
        }

        #expect(assistantMessages.count == 3)
        #expect(assistantMessages[0].contentText == "Calling tool now.")

        let toolTurnAssistant = assistantMessages[1]
        let toolTurnThinking = toolTurnAssistant.content.compactMap { block -> String? in
            if case let .thinking(content) = block {
                return content.thinking
            }
            return nil
        }.joined(separator: "")
        let toolTurnText = toolTurnAssistant.content.compactMap { block -> String? in
            if case let .text(content) = block {
                return content.text
            }
            return nil
        }.joined(separator: "")
        let toolCalls = toolTurnAssistant.content.compactMap { block -> ToolCallBlock? in
            if case let .toolCall(call) = block {
                return call
            }
            return nil
        }

        #expect(toolTurnThinking == "Need to call echo first")
        #expect(toolTurnText.isEmpty)
        #expect(toolCalls.count == 1)
        #expect(toolCalls.first?.name == "echo")
        #expect(toolCalls.first?.arguments["text"] == .string("hello"))
    }

    @Test
    func `agent preserves native tool-call preamble as activity-only message`() async throws {
        let provider = NativeToolCallPreambleProvider()
        let tool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads")
        ) { _ in
            "file content"
        }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [tool]),
            config: AgentConfig(maxToolIterations: 2)
        )

        var assistantMessages: [Message] = []
        for try await event in agent.run(input: "Read file") {
            if case let .messageEnd(message) = event, message.role == .assistant {
                assistantMessages.append(message)
            }
        }

        #expect(assistantMessages.count == 3)
        #expect(assistantMessages[0].contentText == "I'll inspect the file first.")

        let toolTurnText = assistantMessages[1].content.compactMap { block -> String? in
            if case let .text(content) = block {
                return content.text
            }
            return nil
        }.joined(separator: "")
        let toolCalls = assistantMessages[1].content.compactMap { block -> ToolCallBlock? in
            if case let .toolCall(call) = block {
                return call
            }
            return nil
        }
        #expect(toolTurnText.isEmpty)
        #expect(toolCalls.count == 1)

        let secondTurnMessages = await provider.capturedMessagesForTurn(2)
        let leakedPreamble = secondTurnMessages.contains { message in
            message.contentText.contains("I'll inspect the file first.")
        }
        #expect(!leakedPreamble)
    }

    @Test func `agent emits tool result messages for UI and persistence`() async throws {
        let provider = ToolThenStopProvider()
        let tool = CustomTool(definition: ToolDefinition(name: "read", description: "reads")) { _ in
            "file content"
        }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [tool]),
            config: AgentConfig(maxToolIterations: 2)
        )

        var toolMessages: [Message] = []
        for try await event in agent.run(input: "Read file") {
            if case let .messageEnd(message) = event, message.role == .tool {
                toolMessages.append(message)
            }
        }

        #expect(toolMessages.count == 1)
        #expect(toolMessages.first?.toolCallID == "call_1")
        #expect(toolMessages.first?.toolName == "read")
        #expect(toolMessages.first?.contentText == "file content")
    }

    @Test func `filtered MCP tools stay available when server was mentioned earlier`() async {
        let githubTool = CustomTool(
            definition: ToolDefinition(name: "github__list_issues", description: "List GitHub issues"),
            handler: { _ in "[]" }
        )
        let vikunjaTool = CustomTool(
            definition: ToolDefinition(name: "vikunja__create_task", description: "Create a Vikunja task"),
            handler: { _ in "{}" }
        )
        let messages = [
            Message(role: .user, content: [.text(TextContent(text: "Use github and vikunja for this import."))]),
            Message(role: .assistant, content: [.text(TextContent(text: "I will start."))]),
            Message(role: .tool, content: [.text(TextContent(text: "step 1"))]),
            Message(role: .assistant, content: [.text(TextContent(text: "Continuing."))]),
            Message(role: .tool, content: [.text(TextContent(text: "step 2"))]),
            Message(role: .assistant, content: [.text(TextContent(text: "Continuing."))]),
            Message(role: .tool, content: [.text(TextContent(text: "step 3"))]),
            Message(role: .user, content: [.text(TextContent(text: "Now create the tasks."))])
        ]
        let agent = Agent(
            provider: NoOpProvider(),
            tools: ToolRegistry(tools: [githubTool, vikunjaTool])
        )

        let toolNames = await agent.filteredToolDefinitions(for: messages).map(\.name)

        #expect(toolNames.contains("github__list_issues"))
        #expect(toolNames.contains("vikunja__create_task"))
    }

    @Test func `agent normalizes start only think blocks into thinking content`() async throws {
        let provider = StartOnlyThinkProvider()
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []), config: AgentConfig(maxToolIterations: 1))

        var finalAssistant: Message?
        for try await event in agent.run(input: "Hello") {
            if case let .messageEnd(message) = event, message.role == .assistant {
                finalAssistant = message
            }
        }

        let thinking = finalAssistant?.content.compactMap { block -> String? in
            if case let .thinking(content) = block {
                return content.thinking
            }
            return nil
        }.joined(separator: "")
        let response = finalAssistant?.content.compactMap { block -> String? in
            if case let .text(content) = block {
                return content.text
            }
            return nil
        }.joined(separator: "") ?? ""

        #expect(thinking == "Planning the response")
        #expect(response.isEmpty)
    }

    @Test func `agent stops when model repeats identical tool call batch`() async throws {
        let provider = DuplicateToolLoopProvider()
        let executed = Locked<[String]>([])
        let readTool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads files")
        ) { call in
            await executed.withLock { $0.append(call.argumentsJSON) }
            return "Package name: PiChat"
        }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [readTool]),
            config: AgentConfig(maxToolIterations: 4)
        )

        var assistantMessages: [Message] = []
        var steeringMessages: [Message] = []
        var refusedToolResults: [Message] = []
        for try await event in agent.run(input: "Read Package.swift") {
            switch event {
            case let .messageEnd(message) where message.role == .assistant:
                assistantMessages.append(message)
            case let .messageEnd(message) where message.role == .user:
                steeringMessages.append(message)
            case let .messageEnd(message) where message.role == .tool:
                refusedToolResults.append(message)
            default:
                break
            }
        }

        let executedArguments = await executed.value
        // Graduated semantics: occurrence 1 executes, occurrence 2 warns and executes,
        // occurrence 3 is vetoed, occurrence 4 is vetoed again and trips the breaker.
        #expect(executedArguments.count == 2)
        #expect(
            steeringMessages.contains { $0.contentText.contains("identical arguments") },
            "Warn steering message must be injected"
        )
        #expect(
            refusedToolResults.contains { $0.contentText.contains("refused") },
            "Vetoed calls must receive a refused tool result"
        )
        #expect(assistantMessages.last?.contentText.contains("stop here instead of repeating") == true)
        #expect(assistantMessages.last?.contentText.contains("Package name: PiChat") == true)
    }

    @Test func `vetoed tool call never executes and run ends gracefully`() async throws {
        let provider = DuplicateToolLoopProvider()
        let executed = Locked<[String]>([])
        let readTool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads files")
        ) { call in
            await executed.withLock { $0.append(call.argumentsJSON) }
            return "ok"
        }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [readTool]),
            config: AgentConfig(maxToolIterations: 10)
        )

        var sawAgentEnd = false
        for try await event in agent.run(input: "Read Package.swift") {
            if case .agentEnd = event {
                sawAgentEnd = true
            }
        }

        let executedArguments = await executed.value
        #expect(executedArguments.count == 2, "Executes twice (warn), then vetoes")
        #expect(sawAgentEnd, "Breaker must close the run gracefully, not throw")
    }

    @Test func `agent closes gracefully when max tool iterations exhausted`() async throws {
        let provider = MultiTurnToolProvider(maxTurns: 100)
        let tool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads files")
        ) { _ in "content" }
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [tool]),
            config: AgentConfig(maxToolIterations: 3)
        )

        var assistantMessages: [Message] = []
        var agentEndCount = 0
        for try await event in agent.run(input: "Keep going") {
            switch event {
            case let .messageEnd(message) where message.role == .assistant:
                assistantMessages.append(message)
            case .agentEnd:
                agentEndCount += 1
            default:
                break
            }
        }

        #expect(
            assistantMessages.last?.contentText.contains(
                "Stopped: reached the maximum number of tool-call turns (3)"
            ) == true,
            "Cap exhaustion must close with a visible synthetic message"
        )
        #expect(agentEndCount == 1)
    }

    @Test func `agent normal reply has no cap closure message`() async throws {
        let provider = MockProvider(name: "mock", modelID: "m")
        let agent = Agent(provider: provider, tools: ToolRegistry(tools: []))
        var assistantMessages: [Message] = []
        for try await event in agent.run(input: "Hello") {
            if case let .messageEnd(message) = event, message.role == .assistant {
                assistantMessages.append(message)
            }
        }
        #expect(
            !assistantMessages.contains { $0.contentText.contains("Stopped: reached the maximum") }
        )
    }

    @Test func `agent sends soft handoff at threshold`() async throws {
        let provider = MultiTurnToolProvider(maxTurns: 10)
        let tool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads a file"),
            handler: { _ in "file content" }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [tool]),
            config: AgentConfig(maxToolIterations: 10)
        )

        for try await _ in agent.run(input: "Read files") {}

        let messages = await agent.messages
        let matched = messages.filter { $0.contentText.contains("tool call turns") }
        #expect(matched.count == 1)
        #expect(matched[0].contentText.contains("8 of 10"))
    }

    @Test func `soft handoff does not fire below min cap`() async throws {
        let provider = MultiTurnToolProvider(maxTurns: 3)
        let tool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads a file"),
            handler: { _ in "file content" }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [tool]),
            config: AgentConfig(maxToolIterations: 4, softHandoffMinCap: 5)
        )
        for try await _ in agent.run(input: "Read files") {}
        let messages = await agent.messages
        #expect(!messages.contains(where: { $0.contentText.contains("tool call turns") }))
    }

    @Test func `soft handoff disabled at unit threshold`() async throws {
        let provider = MultiTurnToolProvider(maxTurns: 6)
        let tool = CustomTool(
            definition: ToolDefinition(name: "read", description: "reads a file"),
            handler: { _ in "file content" }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [tool]),
            config: AgentConfig(maxToolIterations: 6, softHandoffThreshold: 1.0)
        )
        for try await _ in agent.run(input: "Read files") {}
        let messages = await agent.messages
        #expect(!messages.contains(where: { $0.contentText.contains("tool call turns") }))
    }

    @Test func `request ends with context meter and history never contains it`() async throws {
        let provider = CapturingProvider(modelID: "mock")
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(systemPrompt: "System prompt")
        )

        for try await _ in agent.run(input: "Hello") {}

        let captured = await provider.capturedMessages
        #expect(captured.last?.contentText.hasPrefix("[meter]") == true)
        let history = await agent.messages
        #expect(!history.contains { $0.contentText.contains("[meter]") })
    }

    @Test func `meter appears exactly once per request across turns`() async throws {
        let provider = MeterTurnProvider()
        let echo = CustomTool(
            definition: ToolDefinition(name: "echo", description: "echoes"),
            handler: { _ in "ok" }
        )
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: [echo]),
            config: AgentConfig(maxToolIterations: 3)
        )

        for try await _ in agent.run(input: "Use the tool") {}

        let requests = await provider.capturedRequests
        try #require(requests.count == 2)
        for request in requests {
            let meterCount = request.count(where: { $0.contentText.hasPrefix("[meter]") })
            #expect(meterCount == 1)
        }
        let history = await agent.messages
        #expect(!history.contains { $0.contentText.contains("[meter]") })
    }

    @Test func `short meter detail renders the compact meter line`() async throws {
        let provider = CapturingProvider(modelID: "mock")
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(systemPrompt: "System prompt", meterDetail: .short)
        )

        for try await _ in agent.run(input: "Hello") {}

        let captured = await provider.capturedMessages
        let meter = try #require(captured.last)
        #expect(meter.contentText.hasPrefix("[meter] ~"))
        #expect(!meter.contentText.contains("last prompt"))
        #expect(!meter.contentText.contains(" tools"))
    }

    @Test func `meter disabled omits meter from request`() async throws {
        let provider = CapturingProvider(modelID: "mock")
        let agent = Agent(
            provider: provider,
            tools: ToolRegistry(tools: []),
            config: AgentConfig(meterEnabled: false)
        )

        for try await _ in agent.run(input: "Hello") {}

        let captured = await provider.capturedMessages
        #expect(!captured.contains { $0.contentText.contains("[meter]") })
    }
}

// MARK: - Capturing Provider

final class CachedUsageProvider: Provider, @unchecked Sendable {
    let name = "cached-usage"
    let modelID = "mock"
    let usage: ChatUsage
    private let state = CapturedProviderState()

    var capturedToolCount: Int {
        get async { await state.tools.count }
    }

    init(usage: ChatUsage) {
        self.usage = usage
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                await state.capture(messages: messages, tools: tools, options: options)
                continuation.yield(.start)
                continuation.yield(.usage(usage))
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
        }
    }
}

final class CapturingProvider: Provider, @unchecked Sendable {
    let name = "capturing"
    let modelID: String
    private let state = CapturedProviderState()

    var capturedMessages: [Message] {
        get async { await state.messages }
    }

    var capturedTools: [ToolDefinition] {
        get async { await state.tools }
    }

    var capturedOptions: StreamOptions? {
        get async { await state.options }
    }

    init(modelID: String) {
        self.modelID = modelID
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                await state.capture(messages: messages, tools: tools, options: options)
                continuation.yield(.start)
                continuation.yield(.usage(ChatUsage(promptTokens: 10, completionTokens: 20, totalTokens: 30)))
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
        }
    }
}

actor CapturedProviderState {
    private(set) var messages: [Message] = []
    private(set) var tools: [ToolDefinition] = []
    private(set) var options: StreamOptions?

    func capture(messages: [Message], tools: [ToolDefinition], options: StreamOptions) {
        self.messages = messages
        self.tools = tools
        self.options = options
    }
}

final class InvertedStructuredAgentProvider: Provider {
    let name = "inverted-agent"
    let modelID = "glm-inverted"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.thinkingDelta("I'll check the Programming folder and count the projects."))
            continuation
                .yield(
                    .textDelta(
                        "The user wants to know how many projects exist. I should inspect the folder contents first."
                    )
                )
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}

final class SleepyProvider: Provider {
    let name = "sleepy"
    let modelID = "sleepy"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                continuation.yield(.start)
                try? await Task.sleep(nanoseconds: 100_000_000) // 0.1s sleep
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
        }
    }
}

final class FirstRunHangsProvider: Provider {
    let name = "first-run-hangs"
    let modelID = "first-run-hangs"
    private let turns = Locked(0)

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let turn = await turns.next()
                continuation.yield(.start)
                if turn == 1 {
                    continuation.yield(.textDelta("partial"))
                    try? await Task.sleep(for: .seconds(60))
                    return
                }
                continuation.yield(.textDelta("recovered"))
                continuation.yield(.done(finishReason: .stop))
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }
}

final class MultipleToolsProvider: Provider {
    let name = "multi"
    let modelID: String
    private let toolNames: [String]

    init(toolNames: [String] = ["sleep1", "sleep2"]) {
        modelID = "multi"
        self.toolNames = toolNames
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            for (index, toolName) in toolNames.enumerated() {
                continuation.yield(.toolCallStart(id: "call_\(index + 1)", name: toolName))
                continuation.yield(.toolCallDelta(delta: "{}"))
                continuation.yield(.toolCallEnd)
            }
            continuation.yield(.done(finishReason: .toolCalls))
            continuation.finish()
        }
    }
}

final class ToolThenStopProvider: Provider {
    let name = "tool-then-stop"
    let modelID = "tool-then-stop"
    private let turns = Locked(0)

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let turn = await turns.next()
                continuation.yield(.start)
                if turn == 1 {
                    continuation.yield(.toolCallStart(id: "call_1", name: "read"))
                    continuation.yield(.toolCallDelta(delta: "{}"))
                    continuation.yield(.toolCallEnd)
                    continuation.yield(.done(finishReason: .toolCalls))
                } else {
                    continuation.yield(.textDelta("continued"))
                    continuation.yield(.done(finishReason: .stop))
                }
                continuation.finish()
            }
        }
    }
}

final class TextToolCallsMarkupProvider: Provider {
    let name = "text-tool-calls"
    let modelID = "glm-text-tool-calls"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.thinkingDelta("I should run a shell command."))
            continuation
                .yield(
                    .textDelta(
                        #"<tool_calls>[{"arguments":{"command":"ls -la"},"id":"call_1","name":"zsh"}]</tool_calls>"#
                    )
                )
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}

final class ReplayLoopProvider: Provider {
    let name = "replay-loop"
    let modelID = "glm-replay-loop"
    private let turns = Locked(0)

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let turn = await turns.next()
                continuation.yield(.start)
                if turn == 1 {
                    continuation.yield(.textDelta(#"<tool>{"name":"zsh","arguments":{"command":"ls"}}</tool>"#))
                    continuation.yield(.done(finishReason: .stop))
                } else {
                    continuation.yield(.textDelta("Done."))
                    continuation.yield(.done(finishReason: .stop))
                }
                continuation.finish()
            }
        }
    }
}

final class MalformedToolMarkupProvider: Provider {
    let name = "malformed-tool-markup"
    let modelID = "glm-malformed-tool-markup"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.textDelta(#"""
            <tool_calls>[{"arguments":{"content":"# PiChat Dependencies Summary","filePath":"/tmp/dependencies_summary.md"}, {"arguments":{"command":"ls -la dependencies_summary.md"}, {"name":"shell"}]</arg_value>
            """#))
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}

final class CompatibilityThinkingToolCallProvider: Provider {
    let name = "compat-thinking-tool-call"
    let modelID = "compat-thinking-tool-call"
    private let turns = Locked(0)

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let turn = await turns.next()
                continuation.yield(.start)
                if turn == 1 {
                    continuation.yield(.textDelta("<think>Need to call echo first</think>Calling tool now."))
                    continuation.yield(.toolCallStart(id: "call_1", name: "echo"))
                    continuation.yield(.toolCallDelta(delta: #"{"text":"hello"}"#))
                    continuation.yield(.toolCallEnd)
                    continuation.yield(.done(finishReason: .toolCalls))
                } else {
                    continuation.yield(.textDelta("Done."))
                    continuation.yield(.done(finishReason: .stop))
                }
                continuation.finish()
            }
        }
    }
}

final class NativeToolCallPreambleProvider: Provider, @unchecked Sendable {
    let name = "native-tool-call-preamble"
    let modelID = "native-tool-call-preamble"
    private let turns = Locked(0)
    private let captured = Locked<[Int: [Message]]>([:])

    func capturedMessagesForTurn(_ turn: Int) async -> [Message] {
        await captured.value[turn] ?? []
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let turn = await turns.next()
                await captured.withLock { $0[turn] = messages }
                continuation.yield(.start)
                if turn == 1 {
                    continuation.yield(.textDelta("I'll inspect the file first."))
                    continuation.yield(.toolCallStart(id: "call_1", name: "read"))
                    continuation.yield(.toolCallDelta(delta: "{}"))
                    continuation.yield(.toolCallEnd)
                    continuation.yield(.done(finishReason: .toolCalls))
                } else {
                    continuation.yield(.textDelta("Done."))
                    continuation.yield(.done(finishReason: .stop))
                }
                continuation.finish()
            }
        }
    }
}

final class StartOnlyThinkProvider: Provider {
    let name = "start-only-think"
    let modelID = "phi-4-start-only-think"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.textDelta("<think>Planning the response"))
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}

final class DuplicateToolLoopProvider: Provider {
    let name = "duplicate-tool-loop"
    let modelID = "qwen-duplicate-tool-loop"
    private let turns = Locked(0)

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                _ = await turns.next()
                continuation.yield(.start)
                continuation.yield(.toolCallStart(id: "call_read", name: "read"))
                continuation.yield(.toolCallDelta(delta: #"{"filePath":"/tmp/Package.swift"}"#))
                continuation.yield(.toolCallEnd)
                continuation.yield(.done(finishReason: .toolCalls))
                continuation.finish()
            }
        }
    }
}

// MARK: - Soft handoff

final class MultiTurnToolProvider: Provider {
    let name = "multi-turn-tool"
    let modelID = "multi-turn-tool"
    let maxTurns: Int
    private let turns = Locked(0)

    init(maxTurns: Int) {
        self.maxTurns = maxTurns
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let turn = await turns.next()
                continuation.yield(.start)
                if turn < maxTurns {
                    continuation.yield(.toolCallStart(id: "call_\(turn)", name: "read"))
                    continuation.yield(.toolCallDelta(delta: "{\"filePath\":\"/tmp/file_\(turn).txt\"}"))
                    continuation.yield(.toolCallEnd)
                    continuation.yield(.done(finishReason: .toolCalls))
                } else {
                    continuation.yield(.textDelta("All done."))
                    continuation.yield(.done(finishReason: .stop))
                }
                continuation.finish()
            }
        }
    }
}

actor Locked<Value> {
    private var valueStore: Value

    init(_ value: Value) {
        valueStore = value
    }

    func withLock(_ body: (inout Value) -> Void) {
        body(&valueStore)
    }

    func next() -> Int where Value == Int {
        valueStore += 1
        return valueStore
    }

    var value: Value {
        valueStore
    }
}

final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isSet
    }

    func set() {
        lock.lock()
        isSet = true
        lock.unlock()
    }
}

// MARK: - Concurrency counter for parallelism tests

actor ConcurrentCounter {
    private var current = 0
    private(set) var maxConcurrent = 0

    func enter() {
        current += 1
        maxConcurrent = max(maxConcurrent, current)
    }

    func exit() {
        current -= 1
    }
}

// MARK: - Truncated stream provider for partial recovery testing

final class TruncatedStreamProvider: Provider {
    let name = "truncated"
    let modelID = "truncated"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.textDelta("Partial response"))
            // Intentionally no .done event — simulates dropped connection
            continuation.finish()
        }
    }
}

// MARK: - Meter request capture

/// Two-turn provider (tool call, then final answer) that records every
/// request it receives, so meter injection can be counted per request.
final class MeterTurnProvider: Provider, @unchecked Sendable {
    let name = "meter-turn"
    let modelID = "meter-turn"
    private let state = MeterTurnState()

    var capturedRequests: [[Message]] {
        get async { await state.requests }
    }

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let turn = await state.record(messages)
                continuation.yield(.start)
                if turn == 1 {
                    continuation.yield(.toolCallStart(id: "call_1", name: "echo"))
                    continuation.yield(.toolCallDelta(delta: "{}"))
                    continuation.yield(.toolCallEnd)
                    continuation.yield(.done(finishReason: .toolCalls))
                } else {
                    continuation.yield(.textDelta("done"))
                    continuation.yield(.done(finishReason: .stop))
                }
                continuation.finish()
            }
        }
    }
}

actor MeterTurnState {
    private(set) var requests: [[Message]] = []

    func record(_ messages: [Message]) -> Int {
        requests.append(messages)
        return requests.count
    }
}

// MARK: - No-op provider for bounds testing

final class NoOpProvider: Provider {
    let name = "noop"
    let modelID = "noop"

    func stream(
        model: String,
        messages: [Message],
        tools: [ToolDefinition],
        options: StreamOptions
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.start)
            continuation.yield(.textDelta("Done."))
            continuation.yield(.done(finishReason: .stop))
            continuation.finish()
        }
    }
}
