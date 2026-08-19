import Foundation
import os.log

private let shellToolLog = Logger(subsystem: "plus.agility.PiChat", category: "ShellTool")

private final class CancellableProcess: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?

    func set(_ process: Process) {
        lock.lock()
        self.process = process
        lock.unlock()
    }

    func clear() {
        lock.lock()
        process = nil
        lock.unlock()
    }

    func terminate() {
        lock.lock()
        let process = process
        lock.unlock()
        process?.terminate()
    }
}

private final class PipeCapture: @unchecked Sendable {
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

public struct ShellTool: Tool {
    let workingDirectory: String?

    public let definition = ToolDefinition(
        name: "shell",
        description: "Execute a shell command. Returns stdout and stderr.",
        inputSchema: [
            "type": "object",
            "properties": [
                "command": [
                    "type": "string",
                    "description": "The shell command to execute"
                ],
                "workdir": [
                    "type": "string",
                    "description": "Working directory (defaults to the project folder if set)"
                ],
                "timeoutSeconds": [
                    "type": "integer",
                    "description": "Seconds before the command is terminated (default 120)"
                ]
            ],
            "required": ["command"]
        ]
    )

    public init(workingDirectory: String? = nil) {
        self.workingDirectory = workingDirectory
    }

    public func execute(_ toolCall: ToolCall) async throws -> String {
        let args = try parseArgs(toolCall.argumentsJSON)
        guard let command = args["command"] as? String else {
            return "Error: missing required argument 'command'"
        }

        let workdir = (args["workdir"] as? String) ?? workingDirectory
        let timeoutSeconds = intArg(args, "timeoutSeconds") ?? 120
        let shellPath = Self.detectShell()

        let processBox = CancellableProcess()

        do {
            return try await withTaskCancellationHandler {
                shellToolLog.debug("ShellTool executing: \(command)")
                let process = Process()
                process.executableURL = URL(fileURLWithPath: shellPath)
                process.arguments = ["-c", command]
                process.environment = Self.buildEnvironment(
                    existing: ProcessInfo.processInfo.environment,
                    additionalPathEntries: AppSettings.additionalPathEntries
                )

                if let workdir {
                    process.currentDirectoryURL = URL(fileURLWithPath: workdir)
                }

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                let stdoutCapture = PipeCapture()
                let stderrCapture = PipeCapture()
                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    stdoutCapture.append(handle.availableData)
                }
                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    stderrCapture.append(handle.availableData)
                }
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                processBox.set(process)
                defer {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    processBox.clear()
                }

                try await waitForExit(process, timeoutSeconds: timeoutSeconds, processBox: processBox)
                try Task.checkCancellation()

                stdoutCapture.append(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                stderrCapture.append(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                let stdout = stdoutCapture.stringValue
                let stderr = stderrCapture.stringValue

                var result = ""
                if !stdout.isEmpty {
                    result += stdout
                }
                if !stderr.isEmpty {
                    if !result.isEmpty {
                        result += "\n"
                    }
                    result += stderr
                }
                if result.isEmpty {
                    result = "(no output)"
                }

                return result
            } onCancel: {
                shellToolLog.warning("ShellTool cancellation handler fired for: \(command)")
                processBox.terminate()
            }
        } catch is CancellationError {
            shellToolLog.warning("ShellTool caught CancellationError for: \(command)")
            throw ToolError.executionFailed(ToolAbortError.aborted)
        } catch is ShellTimeoutError {
            processBox.terminate()
            return "Error: command timed out after \(timeoutSeconds)s"
        } catch {
            shellToolLog.error("ShellTool error for '\(command)': \(error.localizedDescription)")
            return "Error executing command: \(error.localizedDescription)"
        }
    }

    static func buildEnvironment(
        existing: [String: String],
        additionalPathEntries: [String]
    ) -> [String: String] {
        var env = existing
        if !additionalPathEntries.isEmpty {
            let existingPath = env["PATH"] ?? "/usr/bin:/bin"
            env["PATH"] = (additionalPathEntries + [existingPath]).joined(separator: ":")
        }
        return env
    }

    private static let cachedShell: String = {
        let candidates = ["/bin/zsh", "/bin/bash", "/bin/sh"]
        return candidates.first { FileManager.default.fileExists(atPath: $0) } ?? "/bin/sh"
    }()

    private static func detectShell() -> String {
        cachedShell
    }

    private func parseArgs(_ json: String) throws -> [String: Any] {
        guard let data = json.data(using: .utf8) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func intArg(_ args: [String: Any], _ key: String) -> Int? {
        if let int = args[key] as? Int {
            return int
        }
        if let number = args[key] as? NSNumber {
            return number.intValue
        }
        if let double = args[key] as? Double {
            return Int(double)
        }
        return nil
    }

    private func waitForExit(
        _ process: Process,
        timeoutSeconds: Int,
        processBox: CancellableProcess
    ) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    let box = OnceResume(continuation)
                    process.terminationHandler = { _ in
                        box.resume()
                    }
                    do {
                        try process.run()
                    } catch {
                        box.resume(throwing: error)
                    }
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(max(1, timeoutSeconds)))
                throw ShellTimeoutError()
            }
            do {
                try await group.next()
                group.cancelAll()
            } catch {
                processBox.terminate()
                group.cancelAll()
                throw error
            }
        }
    }
}

private struct ShellTimeoutError: Error {}

private final class OnceResume: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func resume() {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume()
    }

    func resume(throwing error: Error) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(throwing: error)
    }
}
