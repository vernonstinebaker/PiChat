import Foundation

extension MCPClient {
    func restartStdioProcess(
        command: String,
        arguments: [String],
        environment: [String: String]
    ) throws {
        guard case var .stdio(state) = transportState else {
            throw MCPClientError.invalidResponse
        }
        state.output?.fileHandleForReading.readabilityHandler = nil
        state.error?.fileHandleForReading.readabilityHandler = nil
        state.process?.terminate()
        state.process = nil
        state.input = nil
        state.output = nil
        state.error = nil
        state.errorCapture = nil
        state.outputBuffer.reset()
        state.pendingResponses.removeAll()
        state.cachedErrorText = ""
        state.didDrainError = false
        transportState = .stdio(state)
        isInitialized = false
        idCounter = 0
        try startStdioProcess(command: command, arguments: arguments, environment: environment)
    }

    func startStdioProcess(
        command: String,
        arguments: [String],
        environment: [String: String]
    ) throws {
        guard case let .stdio(state) = transportState else {
            throw MCPClientError.invalidResponse
        }
        let process = try makeStdioProcess(
            command: command,
            arguments: arguments,
            environment: environment
        )
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        let stderrCapture = StdioPipeCapture()
        stderr.fileHandleForReading.readabilityHandler = { handle in
            stderrCapture.append(handle.availableData)
        }
        // Stdout is drained on FileHandle's queue, never on the actor thread.
        let outputBuffer = state.outputBuffer
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                outputBuffer.markEOF()
            } else {
                outputBuffer.append(chunk)
            }
        }
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        try process.run()
        var updated = state
        updated.process = process
        updated.input = stdin
        updated.output = stdout
        updated.error = stderr
        updated.errorCapture = stderrCapture
        updated.outputBuffer.reset()
        updated.cachedErrorText = ""
        updated.didDrainError = false
        transportState = .stdio(updated)
    }

    private func makeStdioProcess(
        command: String,
        arguments: [String],
        environment: [String: String]
    ) throws -> Process {
        let commandParts = arguments.isEmpty ? Self.splitLegacyCommandLine(command) : [command]
        guard let executable = commandParts.first, !executable.isEmpty else {
            throw MCPClientError.processError("Missing MCP stdio command")
        }

        let resolvedArguments = arguments.isEmpty ? Array(commandParts.dropFirst()) : arguments
        let process = Process()
        process.executableURL = URL(
            fileURLWithPath: NSString(string: executable).expandingTildeInPath
        )
        process.arguments = resolvedArguments
        var env = ProcessInfo.processInfo.environment
        if !environment.isEmpty {
            env.merge(environment) { _, new in new }
        }
        let additionalPathEntries = AppSettings.additionalPathEntries
        if !additionalPathEntries.isEmpty {
            let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            env["PATH"] = (additionalPathEntries + [existingPath]).joined(separator: ":")
        }
        process.environment = env
        return process
    }

    func sendStdioRPC(method: String, params: JSONValue, id: Int) async throws -> JSONValue {
        let body: JSONValue = .object([
            "jsonrpc": .string("2.0"),
            "id": .int(id),
            "method": .string(method),
            "params": params
        ])
        try writeStdioMessage(body)
        return try await readStdioResponse(expectedID: id)
    }

    func sendStdioNotification(method: String) throws {
        let body: JSONValue = .object([
            "jsonrpc": .string("2.0"),
            "method": .string(method)
        ])
        try writeStdioMessage(body)
    }

    func writeStdioMessage(_ body: JSONValue) throws {
        guard case let .stdio(state) = transportState else {
            throw MCPClientError.invalidResponse
        }
        do {
            try state.input?.fileHandleForWriting.write(contentsOf: MCPStdioCodec.encode(body))
        } catch {
            throw makeStdioFailure(fallback: error)
        }
    }

    /// Awaits the response with `expectedID`, parking any other responses
    /// that arrive first so their own callers can claim them. Concurrent
    /// calls against one server interleave on the shared stdio pipe, so
    /// replies must be routed by request id, not arrival order.
    func readStdioResponse(expectedID: Int) async throws -> JSONValue {
        guard case let .stdio(initial) = transportState, initial.output != nil else {
            throw MCPClientError.invalidResponse
        }

        while true {
            guard case let .stdio(state) = transportState else {
                throw MCPClientError.invalidResponse
            }
            if let stored = takePendingResponse(expectedID) {
                if let error = stored.error {
                    throw MCPClientError.rpcError(error.code, error.message)
                }
                return stored.result ?? .null
            }

            if let payload = state.outputBuffer.extractFrame() {
                if let decoded = decodeResponseFrame(payload), let id = decoded.id {
                    storePendingResponse(decoded, id: id)
                }
                continue
            }

            if state.outputBuffer.isAtEOF {
                throw makeStdioFailure()
            }
            if Task.isCancelled {
                throw CancellationError()
            }
            if let process = state.process, !process.isRunning {
                // Give a just-exited process a moment to flush stderr first.
                _ = drainStdioErrorText()
                throw makeStdioFailure()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func takePendingResponse(_ id: Int) -> JSONRPCResponse? {
        guard
            case var .stdio(state) = transportState,
            let response = state.pendingResponses.removeValue(forKey: id) else { return nil }
        transportState = .stdio(state)
        return response
    }

    private func storePendingResponse(_ response: JSONRPCResponse, id: Int) {
        guard case var .stdio(state) = transportState else { return }
        state.pendingResponses[id] = response
        transportState = .stdio(state)
    }

    private func decodeResponseFrame(_ payload: Data) -> JSONRPCResponse? {
        guard !payload.isEmpty else { return nil }
        return try? JSONDecoder().decode(JSONRPCResponse.self, from: payload)
    }

    func makeStdioFailure(fallback: Error? = nil) -> Error {
        let stderrText = drainStdioErrorText()
        if !stderrText.isEmpty {
            return MCPClientError.processError(stderrText)
        }

        if
            case let .stdio(state) = transportState,
            let process = state.process,
            !process.isRunning
        {
            return MCPClientError.processError("MCP process exited with status \(process.terminationStatus)")
        }

        return fallback ?? MCPClientError.invalidResponse
    }

    func drainStdioErrorText() -> String {
        guard case var .stdio(state) = transportState else { return "" }
        if state.didDrainError {
            return state.cachedErrorText
        }

        state.didDrainError = true
        if let capture = state.errorCapture {
            state.cachedErrorText = capture.stringValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if
            let process = state.process,
            !process.isRunning,
            let handle = state.error?.fileHandleForReading
        {
            let data = handle.readDataToEndOfFile()
            if !data.isEmpty {
                state.errorCapture?.append(data)
                state.cachedErrorText = state.errorCapture?.stringValue
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
        }
        transportState = .stdio(state)
        return state.cachedErrorText
    }

    static func splitLegacyCommandLine(_ input: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var quote: Character?
        var escaping = false

        for character in input {
            if escaping {
                current.append(character)
                escaping = false
                continue
            }

            if character == "\\" {
                escaping = true
                continue
            }

            if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                } else {
                    current.append(character)
                }
                continue
            }

            switch character {
            case "\"", "'":
                quote = character
            case " ", "\t", "\n":
                finishLegacyCommandToken(&current, into: &parts)
            default:
                current.append(character)
            }
        }

        if escaping {
            current.append("\\")
        }

        finishLegacyCommandToken(&current, into: &parts)
        return parts
    }

    static func finishLegacyCommandToken(_ current: inout String, into parts: inout [String]) {
        guard !current.isEmpty else { return }
        parts.append(current)
        current.removeAll(keepingCapacity: true)
    }
}
