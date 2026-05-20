import Foundation

public struct WriteTool: Tool {
    let workingDirectory: String?

    public let definition = ToolDefinition(
        name: "write",
        description: "Write content to a file, creating or overwriting it.",
        inputSchema: [
            "type": "object",
            "properties": [
                "filePath": [
                    "type": "string",
                    "description": "Absolute path, or relative to the project folder."
                ],
                "content": [
                    "type": "string",
                    "description": "Content to write to the file"
                ]
            ],
            "required": ["filePath", "content"]
        ]
    )

    public init(workingDirectory: String? = nil) {
        self.workingDirectory = workingDirectory
    }

    public func execute(_ toolCall: ToolCall) async throws -> String {
        let args = try parseArgs(toolCall.argumentsJSON)
        guard
            let filePath = args["filePath"] as? String,
            let content = args["content"] as? String else
        {
            return "Error: missing required arguments. Need 'filePath' and 'content'."
        }

        let url = resolved(path: filePath)
        let directory = url.deletingLastPathComponent()

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
            return "Successfully wrote \(content.count) bytes to \(url.path)"
        } catch {
            return "Error writing file: \(error.localizedDescription)"
        }
    }

    private func resolved(path: String) -> URL {
        if (path as NSString).isAbsolutePath {
            return URL(fileURLWithPath: path)
        }
        if let base = workingDirectory {
            return URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent(path)
        }
        return URL(fileURLWithPath: path)
    }

    private func parseArgs(_ json: String) throws -> [String: Any] {
        guard let data = json.data(using: .utf8) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
