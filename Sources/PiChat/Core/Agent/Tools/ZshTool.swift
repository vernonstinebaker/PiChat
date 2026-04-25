import Foundation

public struct ZshTool: Tool {
    public static let definition = ToolDefinition(
        name: "zsh",
        description: "Execute a shell command using zsh. Returns stdout and stderr.",
        inputSchema: [
            "type": "object",
            "properties": [
                "command": [
                    "type": "string",
                    "description": "The shell command to execute"
                ],
                "workdir": [
                    "type": "string",
                    "description": "Optional working directory for the command"
                ]
            ],
            "required": ["command"]
        ]
    )

    public init() {}

    public func execute(_ toolCall: ToolCall) async throws -> String {
        let args = try parseArgs(toolCall.argumentsJSON)
        guard let command = args["command"] as? String else {
            return "Error: missing required argument 'command'"
        }

        let workdir = args["workdir"] as? String

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", command]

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

    private func parseArgs(_ json: String) throws -> [String: Any] {
        guard let data = json.data(using: .utf8) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
