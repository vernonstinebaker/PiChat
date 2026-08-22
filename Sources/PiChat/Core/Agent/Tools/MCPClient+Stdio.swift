import Foundation

final class StdioPipeCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    var stringValue: String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

/// Thread-safe stdout buffer fed by the readabilityHandler (which runs on
/// FileHandle's own queue) and drained by `readStdioLine` on the client actor.
/// The actor must never call the blocking `availableData` — that would freeze
/// its executor and make `terminate()` (the timeout escape hatch) impossible.
final class StdioOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var eof = false

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func markEOF() {
        lock.lock()
        eof = true
        lock.unlock()
    }

    var isAtEOF: Bool {
        lock.lock()
        defer { lock.unlock() }
        return eof
    }

    func extractFrame() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        var copy = data
        guard let payload = MCPStdioCodec.extract(from: &copy) else { return nil }
        data = copy
        return payload
    }

    func reset() {
        lock.lock()
        data.removeAll()
        eof = false
        lock.unlock()
    }
}

extension MCPClient {
    func restartStdioProcess(
        command: String,
        arguments: [String],
        environment: [String: String]?
    ) throws {
        stdioOutput?.fileHandleForReading.readabilityHandler = nil
        stdioError?.fileHandleForReading.readabilityHandler = nil
        stdioProcess?.terminate()
        stdioProcess = nil
        stdioInput = nil
        stdioOutput = nil
        stdioError = nil
        stdioErrorCapture = nil
        stdioOutputBuffer.reset()
        pendingStdioResponses.removeAll()
        cachedStdioErrorText = ""
        didDrainStdioError = false
        isInitialized = false
        idCounter = 0
        try startStdioProcess(command: command, arguments: arguments, environment: environment)
    }

    func startStdioProcess(
        command: String,
        arguments: [String],
        environment: [String: String]?
    ) throws {
        let process = Process()
        let commandParts = arguments.isEmpty ? Self.splitLegacyCommandLine(command) : [command]
        guard let executable = commandParts.first, !executable.isEmpty else {
            throw MCPClientError.processError("Missing MCP stdio command")
        }

        let resolvedArguments = arguments.isEmpty ? Array(commandParts.dropFirst()) : arguments
        let expandedCommand = NSString(string: executable).expandingTildeInPath
        process.executableURL = URL(fileURLWithPath: expandedCommand)
        process.arguments = resolvedArguments
        var env = ProcessInfo.processInfo.environment
        if let environment, !environment.isEmpty {
            env.merge(environment) { _, new in new }
        }
        let additionalPathEntries = AppSettings.additionalPathEntries
        if !additionalPathEntries.isEmpty {
            let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            env["PATH"] = (additionalPathEntries + [existingPath]).joined(separator: ":")
        }
        process.environment = env

        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        let stderrCapture = StdioPipeCapture()
        stderr.fileHandleForReading.readabilityHandler = { handle in
            stderrCapture.append(handle.availableData)
        }
        // Stdout is drained on FileHandle's queue, never on the actor thread.
        let outputBuffer = stdioOutputBuffer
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
        stdioProcess = process
        stdioInput = stdin
        stdioOutput = stdout
        stdioError = stderr
        stdioErrorCapture = stderrCapture
        stdioOutputBuffer.reset()
        cachedStdioErrorText = ""
        didDrainStdioError = false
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
        do {
            try stdioInput?.fileHandleForWriting.write(contentsOf: MCPStdioCodec.encode(body))
        } catch {
            throw makeStdioFailure(fallback: error)
        }
    }

    /// Awaits the response with `expectedID`, parking any other responses
    /// that arrive first so their own callers can claim them. Concurrent
    /// calls against one server interleave on the shared stdio pipe, so
    /// replies must be routed by request id, not arrival order.
    func readStdioResponse(expectedID: Int) async throws -> JSONValue {
        guard stdioOutput != nil else {
            throw MCPClientError.invalidResponse
        }

        while true {
            if let stored = pendingStdioResponses.removeValue(forKey: expectedID) {
                if let error = stored.error {
                    throw MCPClientError.rpcError(error.code, error.message)
                }
                return stored.result ?? .null
            }

            if let payload = stdioOutputBuffer.extractFrame() {
                if
                    !payload.isEmpty,
                    let decoded = try? JSONDecoder().decode(JSONRPCResponse.self, from: payload),
                    let id = decoded.id
                {
                    pendingStdioResponses[id] = decoded
                }
                continue
            }

            if stdioOutputBuffer.isAtEOF {
                throw makeStdioFailure()
            }
            if Task.isCancelled {
                throw CancellationError()
            }
            if let process = stdioProcess, !process.isRunning {
                // Give a just-exited process a moment to flush stderr first.
                _ = drainStdioErrorText()
                throw makeStdioFailure()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func makeStdioFailure(fallback: Error? = nil) -> Error {
        let stderrText = drainStdioErrorText()
        if !stderrText.isEmpty {
            return MCPClientError.processError(stderrText)
        }

        if let process = stdioProcess, !process.isRunning {
            return MCPClientError.processError("MCP process exited with status \(process.terminationStatus)")
        }

        return fallback ?? MCPClientError.invalidResponse
    }

    func drainStdioErrorText() -> String {
        if didDrainStdioError {
            return cachedStdioErrorText
        }

        didDrainStdioError = true

        if let capture = stdioErrorCapture {
            cachedStdioErrorText = capture.stringValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard
            let process = stdioProcess,
            !process.isRunning,
            let handle = stdioError?.fileHandleForReading else
        {
            return cachedStdioErrorText
        }

        let data = handle.readDataToEndOfFile()
        if !data.isEmpty {
            stdioErrorCapture?.append(data)
            cachedStdioErrorText = stdioErrorCapture?.stringValue
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        return cachedStdioErrorText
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

enum MCPStdioCodec {
    /// MCP stdio frames messages as newline-delimited JSON. (The read side
    /// also tolerates LSP-style Content-Length framing from older servers.)
    static func encode(_ body: JSONValue) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        var payload = try encoder.encode(body)
        payload.append(UInt8(ascii: "\n"))
        return payload
    }

    static func extract(from buffer: inout Data) -> Data? {
        if buffer.isEmpty {
            return nil
        }
        if let framed = extractContentLength(from: &buffer) {
            return framed
        }
        if buffer.first == UInt8(ascii: "{") {
            if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[..<newline]
                buffer.removeSubrange(..<buffer.index(after: newline))
                return Data(line)
            }
        }
        return nil
    }

    private static func extractContentLength(from buffer: inout Data) -> Data? {
        let headerMark = Data("Content-Length:".utf8)
        guard buffer.starts(with: headerMark) else { return nil }
        let separator = Data("\r\n\r\n".utf8)
        guard let sep = buffer.range(of: separator) else { return nil }
        let header = buffer[..<sep.lowerBound]
        guard let headerText = String(data: header, encoding: .utf8) else { return nil }
        let digits = headerText.drop { !$0.isNumber }.prefix { $0.isNumber }
        guard let length = Int(digits), length >= 0 else { return nil }
        let bodyStart = sep.upperBound
        let bodyEnd = buffer.index(bodyStart, offsetBy: length, limitedBy: buffer.endIndex)
        guard let bodyEnd, buffer.distance(from: bodyStart, to: bodyEnd) == length else {
            return nil
        }
        let payload = Data(buffer[bodyStart ..< bodyEnd])
        buffer.removeSubrange(..<bodyEnd)
        return payload
    }
}
