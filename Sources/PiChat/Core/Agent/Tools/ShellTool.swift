import Foundation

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
        let shellPath = Self.detectShell()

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
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
            process.waitUntilExit()

            let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

            let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
            let stderr = String(data: stderrData, encoding: .utf8) ?? ""

            var result = ""
            if !stdout.isEmpty {
                result += stdout
            }
            if !stderr.isEmpty {
                if !result.isEmpty { result += "\n" }
                result += stderr
            }
            if result.isEmpty {
                result = "(no output)"
            }

            return result
        } catch {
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
}
