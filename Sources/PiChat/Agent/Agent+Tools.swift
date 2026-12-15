import Foundation

extension Agent {
    func parseToolCalls(_ streamCalls: [StreamToolCall], assistantMessageID: UUID) -> [ToolCall] {
        guard !streamCalls.isEmpty else {
            return parseXMLToolCallsFromMessages(assistantMessageID: assistantMessageID)
        }
        return streamCalls.filter(\.hasValidIdentity).map { tc in
            ToolCall(id: tc.id, name: tc.name, argumentsJSON: tc.argumentsJSON)
        }
    }

    func filteredToolDefinitions(for requestMessages: [Message]) -> [ToolDefinition] {
        let allTools = tools.allTools()
        agentLog.debug("filteredToolDefinitions: \(allTools.count) total tools registered")
        guard !allTools.isEmpty else { return [] }

        var builtinDefs = allTools.compactMap { tool -> ToolDefinition? in
            tool.definition.name.contains("__") ? nil : tool.definition
        }
        if config.contextToolEnabled, !builtinDefs.contains(where: { $0.name == contextToolDefinition.name }) {
            builtinDefs.append(contextToolDefinition)
        }
        let mcpTools = allTools.filter { $0.definition.name.contains("__") }
        let mcpByName = Dictionary(uniqueKeysWithValues: mcpTools.map {
            ($0.definition.name.lowercased(), $0.definition)
        })

        func emit(_ mcpDefs: [ToolDefinition]) -> [ToolDefinition] {
            rankToolDefinitions(builtinDefs + mcpDefs)
        }

        let context = ToolMatchContext(messages: requestMessages)
        guard !context.isEmpty else {
            return emit([])
        }

        if context.latestUserText.isToolInventoryRequest {
            return emit([])
        }

        let index = MCPToolKeywordIndex(tools: mcpTools.map(\.definition))
        let ranked = index.rankedCandidates(for: context)
        let exactNames = index.exactNameMentions(in: context)

        var selected = exposedMCPNames
        selected.formUnion(context.recentToolNames.filter { mcpByName[$0] != nil })
        selected.formUnion(exactNames)

        let cap = config.maxMCPSchemasPerRequest
        if selected.count < cap {
            let newcomers = ranked.map(\.name).filter { !selected.contains($0) }
            selected.formUnion(newcomers.prefix(cap - selected.count))
        }

        exposedMCPNames.formUnion(selected)

        let mcpDefs = selected.compactMap { mcpByName[$0] }
        agentLog.debug(
            "filteredToolDefinitions: \(mcpTools.count) MCP tools, exposing \(mcpDefs.count): \(mcpDefs.map(\.name).sorted().joined(separator: ", "))"
        )
        return emit(mcpDefs)
    }

    func parseXMLToolCallsFromMessages(assistantMessageID: UUID) -> [ToolCall] {
        var result: [ToolCall] = []
        for msg in messages where msg.role == .assistant && msg.id == assistantMessageID {
            for block in msg.content {
                if case let .text(text) = block {
                    let parsed = ToolCallParser.extract(from: text.text)
                    result.append(contentsOf: parsed)
                } else if case let .toolCall(toolCall) = block, toolCall.hasValidIdentity {
                    result.append(ToolCall(
                        id: toolCall.id,
                        name: toolCall.name,
                        argumentsJSON: encodeToolCallArguments(toolCall.arguments)
                    ))
                }
            }
        }
        return result
    }
}

struct StreamToolCall {
    var id: String
    var name: String
    var argumentsJSON: String

    var hasValidIdentity: Bool {
        isValidToolCallIdentity(id: id, name: name)
    }
}

extension ToolCallBlock {
    var hasValidIdentity: Bool {
        isValidToolCallIdentity(id: id, name: name)
    }
}

private enum ToolBatchEvent {
    case abort
    case signalLost
    case result(ToolCall, Result<ToolOutput, Error>)
}

extension Agent {
    func executeToolBatches(
        _ executableCalls: [ToolCall],
        allToolCalls: [ToolCall],
        abort: AbortSignal?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async {
        let batches = ToolScheduler().planBatches(executableCalls)
        let maxConcurrent = config.maxConcurrentTools
        var abortedDuringTools = false
        for batch in batches {
            if let abort, abort.isAborted {
                agentLog.debug("Tool batch skipped: abort signal set before batch")
                abortedDuringTools = true
                break
            }
            var batchIndex = 0
            while batchIndex < batch.count {
                let subBatchEnd = min(batchIndex + maxConcurrent, batch.count)
                let subBatch = Array(batch[batchIndex ..< subBatchEnd])
                if await executeToolSubBatch(subBatch, abort: abort, continuation: continuation) {
                    abortedDuringTools = true
                    break
                }
                batchIndex = subBatchEnd
            }
            if abortedDuringTools { break }
        }
        if abortedDuringTools {
            emitAbortedToolResults(for: allToolCalls, continuation: continuation)
        }
    }

    private func executeToolSubBatch(
        _ calls: [ToolCall],
        abort: AbortSignal?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async -> Bool {
        let localTools = tools
        let approvalHandler = config.toolApprovalHandler
        var aborted = false
        await withTaskGroup(of: ToolBatchEvent.self) { group in
            var pending = 0
            for call in calls {
                if let abort, abort.isAborted {
                    agentLog.debug("Tool \(call.name) skipped: abort signal set before launch")
                    aborted = true
                    break
                }
                continuation.yield(.toolExecutionStart(toolCallID: call.id, toolName: call.name))
                if
                    let approvalHandler,
                    await toolCallDenied(call, handler: approvalHandler, continuation: continuation)
                {
                    continue
                }
                group.addTask {
                    await runToolTask(call: call, tools: localTools, abort: abort)
                }
                pending += 1
            }
            if let abort, pending > 0 {
                group.addTask {
                    let wasAborted = await abort.wait()
                    return wasAborted ? .abort : .signalLost
                }
            }
            aborted = await drainToolGroup(group: &group, pending: pending, continuation: continuation) || aborted
        }
        return aborted
    }

    private func drainToolGroup(
        group: inout TaskGroup<ToolBatchEvent>,
        pending initialPending: Int,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async -> Bool {
        var pending = initialPending
        var abortedDuring = false
        let truncator = ToolOutputTruncator()
        let artifactRedactor = ToolOutputArtifactRedactor()
        while pending > 0 {
            if Task.isCancelled {
                agentLog.warning("Tool batch runner Task.isCancelled while waiting for results")
                abortedDuring = true
                group.cancelAll()
            }
            guard let event = await group.next() else {
                agentLog.warning(
                    "Tool batch runner group.next() returned nil with \(pending) pending results"
                )
                break
            }
            switch event {
            case .abort:
                agentLog.debug("Tool batch runner received .abort event")
                abortedDuring = true
                group.cancelAll()
            case .signalLost:
                agentLog.debug("Tool batch runner abort signal deallocated without explicit abort; continuing")
            case let .result(call, result):
                pending -= 1
                await handleToolResult(
                    call: call,
                    result: result,
                    truncator: truncator,
                    artifactRedactor: artifactRedactor,
                    continuation: continuation
                )
            }
        }
        group.cancelAll()
        return abortedDuring
    }

    private func toolCallDenied(
        _ call: ToolCall,
        handler: ToolApprovalHandler,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async -> Bool {
        let request = ToolApprovalRequest(
            toolCallID: call.id,
            toolName: call.name,
            arguments: call.argumentsJSON
        )
        let decision = await handler(request)
        guard case let .deny(reason) = decision else { return false }
        let error = ToolError.executionFailed(ToolApprovalDenialError(reason: reason))
        continuation.yield(.toolExecutionEnd(
            toolCallID: call.id,
            toolName: call.name,
            result: .failure(error)
        ))
        let deniedMessage = Message(
            role: .tool,
            content: [.text(TextContent(text: "Error: Tool denied: \(reason)"))],
            toolCallID: call.id,
            toolName: call.name
        )
        messages.append(deniedMessage)
        continuation.yield(.messageStart(deniedMessage))
        continuation.yield(.messageEnd(deniedMessage))
        return true
    }

    private func emitAbortedToolResults(
        for calls: [ToolCall],
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) {
        for call in calls where !hasToolResult(for: call) {
            let result: Result<String, Error> = .failure(
                ToolError.executionFailed(ToolAbortError.aborted)
            )
            continuation.yield(.toolExecutionEnd(
                toolCallID: call.id,
                toolName: call.name,
                result: result
            ))
            let message = Message(
                role: .tool,
                content: [.text(TextContent(text: "Error: \(ToolAbortError.aborted.localizedDescription)"))],
                toolCallID: call.id,
                toolName: call.name
            )
            messages.append(message)
            continuation.yield(.messageStart(message))
            continuation.yield(.messageEnd(message))
        }
    }

    private func hasToolResult(for call: ToolCall) -> Bool {
        messages.contains { $0.role == .tool && $0.toolCallID == call.id }
    }
}

private func runToolTask(
    call: ToolCall,
    tools: ToolRegistry,
    abort: AbortSignal?
) async -> ToolBatchEvent {
    if let abort, abort.isAborted {
        agentLog.debug("Tool \(call.name) task aborted before execution: abort signal set")
        return toolFailureEvent(call, error: ToolAbortError.aborted)
    }
    do {
        agentLog.debug("Tool \(call.name) starting execution")
        let result = try await tools.executeOutput(toolCall: call)
        if Task.isCancelled {
            let abortSet = abort?.isAborted ?? false
            agentLog.warning("Tool \(call.name) task cancelled after execution (abortSignalSet=\(abortSet))")
            return toolFailureEvent(
                call,
                error: abortSet ? ToolAbortError.aborted : ToolAbortError.unexpectedCancellation
            )
        }
        agentLog.debug("Tool \(call.name) finished execution successfully")
        return .result(call, .success(result))
    } catch is CancellationError {
        let abortSet = abort?.isAborted ?? false
        agentLog.warning("Tool \(call.name) caught CancellationError (abortSignalSet=\(abortSet))")
        return toolFailureEvent(
            call,
            error: abortSet ? ToolAbortError.aborted : ToolAbortError.unexpectedCancellation
        )
    } catch {
        agentLog.error("Tool \(call.name) execution error: \(error.localizedDescription)")
        return .result(call, .failure(error))
    }
}

private func toolFailureEvent(_ call: ToolCall, error: Error) -> ToolBatchEvent {
    .result(call, .failure(ToolError.executionFailed(error)))
}
