import Foundation

public struct ReadTool: Tool {
    public static let definition = ToolDefinition(
        name: "read",
        description: "Read the contents of a file at the given path.",
        inputSchema: [
            "type": "object",
            "properties": [
                "filePath": [
                    "type": "string",
                    "description": "Absolute path to the file to read"
                ]
            ],
            "required": ["filePath"]
        ]
    )

    public init() {}

    public func execute(_ toolCall: ToolCall) async throws -> String {
        let args = try parseArgs(toolCall.argumentsJSON)
        guard let filePath = args["filePath"] as? String else {
            return "Error: missing required argument 'filePath'"
        }

        let url = URL(fileURLWithPath: filePath)
        guard url.isFileURL else {
            return "Error: not a valid file path: \(filePath)"
        }

        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            return "Error reading file: \(error.localizedDescription)"
        }
    }

    private func parseArgs(_ json: String) throws -> [String: Any] {
        guard let data = json.data(using: .utf8) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
