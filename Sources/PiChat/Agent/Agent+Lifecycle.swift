import Foundation

public extension Agent {
    var isIdle: Bool {
        !isRunning
    }

    nonisolated func run(
        input: String,
        abort: AbortSignal? = nil
    ) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self._runWithContinuation(
                    input: input,
                    abort: abort,
                    continuation: continuation
                )
                if !Task.isCancelled {
                    continuation.finish()
                }
            }
            continuation.onTermination = { @Sendable _ in
                agentLog.debug("Agent.run stream continuation terminated – cancelling agent task")
                task.cancel()
            }
        }
    }

    nonisolated func run(
        messages: [Message],
        abort: AbortSignal? = nil
    ) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self._runMessagesWithContinuation(
                    messages: messages,
                    abort: abort,
                    continuation: continuation
                )
                if !Task.isCancelled {
                    continuation.finish()
                }
            }
            continuation.onTermination = { @Sendable _ in
                agentLog.debug("Agent.runMessages stream continuation terminated – cancelling agent task")
                task.cancel()
            }
        }
    }

    func waitUntilIdle() async {
        while isRunning {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @discardableResult
    func reset(messages: [Message] = []) -> Bool {
        guard !isRunning else {
            return false
        }
        self.messages = messages
        exposedMCPNames = []
        queue = MessageQueue(onOverflow: { agentLog.warning("\($0)") })
        return true
    }

    func applyConfig(_ config: AgentConfig) {
        self.config = config
    }

    func seedExposedMCPNames(_ names: [String]) {
        exposedMCPNames.formUnion(names.map { $0.lowercased() }.filter { $0.contains("__") })
    }
}

extension Agent {
    func _runWithContinuation(
        input: String,
        abort: AbortSignal?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async {
        guard !isRunning else {
            continuation.yield(.error("Agent is already running"))
            continuation.finish()
            return
        }
        isRunning = true
        defer { isRunning = false }

        let userMessage = Message(
            role: .user,
            content: [.text(TextContent(text: input))]
        )
        messages.append(userMessage)
        continuation.yield(.agentStart)
        continuation.yield(.messageStart(userMessage))
        continuation.yield(.messageEnd(userMessage))

        do {
            try await runLoop(abort: abort, continuation: continuation)
            continuation.yield(.agentEnd)
        } catch let error as PiChatError {
            continuation.yield(.error(error.localizedDescription))
        } catch {
            let wrapped = PiChatError.wrapProviderError(error, providerName: provider.name)
            continuation.yield(.error(wrapped.localizedDescription))
        }
    }

    func _runMessagesWithContinuation(
        messages inputMessages: [Message],
        abort: AbortSignal?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async {
        guard !isRunning else {
            continuation.yield(.error("Agent is already running"))
            continuation.finish()
            return
        }
        isRunning = true
        defer { isRunning = false }

        for msg in inputMessages {
            messages.append(msg)
            continuation.yield(.messageStart(msg))
            continuation.yield(.messageEnd(msg))
        }
        continuation.yield(.agentStart)
        do {
            try await runLoop(abort: abort, continuation: continuation)
            continuation.yield(.agentEnd)
        } catch let error as PiChatError {
            continuation.yield(.error(error.localizedDescription))
        } catch {
            let wrapped = PiChatError.wrapProviderError(error, providerName: provider.name)
            continuation.yield(.error(wrapped.localizedDescription))
        }
    }
}
