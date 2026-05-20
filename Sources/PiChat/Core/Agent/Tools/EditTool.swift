import Foundation

public struct EditTool: Tool {
    let workingDirectory: String?

    public let definition = ToolDefinition(
        name: "edit",
        description: "Perform exact string replacements in a file.",
        inputSchema: [
            "type": "object",
            "properties": [
                "filePath": [
                    "type": "string",
                    "description": "Absolute path, or relative to the project folder."
                ],
                "oldString": [
                    "type": "string",
                    "description": "The exact text to find and replace"
                ],
                "newString": [
                    "type": "string",
                    "description": "The text to replace it with"
                ],
                "replaceAll": [
                    "type": "boolean",
                    "description": "Replace all occurrences (default: false)"
                ]
            ],
            "required": ["filePath", "oldString", "newString"]
        ]
    )

    public init(workingDirectory: String? = nil) {
        self.workingDirectory = workingDirectory
    }

    public func execute(_ toolCall: ToolCall) async throws -> String {
        let args = try parseArgs(toolCall.argumentsJSON)
        guard
            let filePath = args["filePath"] as? String,
            let oldString = args["oldString"] as? String,
            let newString = args["newString"] as? String else
        {
            return "Error: missing required arguments. Need 'filePath', 'oldString', and 'newString'."
        }

        let url = resolved(path: filePath)
        let replaceAll = (args["replaceAll"] as? Bool) ?? false

        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            let updated: String
            let count: Int

            if replaceAll {
                var c = 0
                var result = content
                while result.range(of: oldString) != nil {
                    if let range = result.range(of: oldString) {
                        result.replaceSubrange(range, with: newString)
                        c += 1
                    }
                }
                updated = result
                count = c
            } else {
                guard let range = content.range(of: oldString) else {
                    return "Error: 'oldString' not found in file."
                }
                updated = content.replacingCharacters(in: range, with: newString)
                count = 1
            }

            try updated.write(to: url, atomically: true, encoding: .utf8)
            return "Successfully made \(count) replacement(s) in \(url.path)"
        } catch {
            return "Error editing file: \(error.localizedDescription)"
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
