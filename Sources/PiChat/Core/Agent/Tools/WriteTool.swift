import Foundation

public struct WriteTool: Tool {
    public static let definition = ToolDefinition(
        name: "write",
        description: "Write content to a file, creating or overwriting it.",
        inputSchema: [
            "type": "object",
            "properties": [
                "filePath": [
                    "type": "string",
                    "description": "Absolute path to the file to write"
                ],
                "content": [
                    "type": "string",
                    "description": "Content to write to the file"
                ]
            ],
            "required": ["filePath", "content"]
        ]
    )

    public init() {}

    public func execute(_ toolCall: ToolCall) async throws -> String {
        let args = try parseArgs(toolCall.argumentsJSON)
        guard
            let filePath = args["filePath"] as? String,
            let content = args["content"] as? String else
        {
            return "Error: missing required arguments. Need 'filePath' and 'content'."
        }

        let url = URL(fileURLWithPath: filePath)
        let directory = url.deletingLastPathComponent()

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
            return "Successfully wrote \(content.count) bytes to \(filePath)"
        } catch {
            return "Error writing file: \(error.localizedDescription)"
        }
    }

    private func parseArgs(_ json: String) throws -> [String: Any] {
        guard let data = json.data(using: .utf8) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
