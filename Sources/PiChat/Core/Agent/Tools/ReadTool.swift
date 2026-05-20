import Foundation

public struct ReadTool: Tool {
    let workingDirectory: String?

    public let definition = ToolDefinition(
        name: "read",
        description: "Read the contents of a file at the given path.",
        inputSchema: [
            "type": "object",
            "properties": [
                "filePath": [
                    "type": "string",
                    "description": "Absolute path, or relative to the project folder."
                ]
            ],
            "required": ["filePath"]
        ]
    )

    public init(workingDirectory: String? = nil) {
        self.workingDirectory = workingDirectory
    }

    public func execute(_ toolCall: ToolCall) async throws -> String {
        let args = try parseArgs(toolCall.argumentsJSON)
        guard let filePath = args["filePath"] as? String else {
            return "Error: missing required argument 'filePath'"
        }

        let url = resolved(path: filePath)

        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            return "Error reading file: \(error.localizedDescription)"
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
