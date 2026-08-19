import Foundation

public struct ReadTool: Tool {
    public static let defaultLineLimit = 200
    public static let maxReadBytes = 512_000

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
                ],
                "offset": [
                    "type": "integer",
                    "description": "1-based line number to start at"
                ],
                "limit": [
                    "type": "integer",
                    "description": "Max lines to return"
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
        let explicitOffset = intArg(args, "offset")
        let explicitLimit = intArg(args, "limit")

        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = handle.readData(ofLength: Self.maxReadBytes + 1)
            let truncatedBytes = data.count > Self.maxReadBytes
            let slice = truncatedBytes ? data.prefix(Self.maxReadBytes) : data[...]
            guard let text = String(data: Data(slice), encoding: .utf8) else {
                return "Error reading file: file is not valid UTF-8"
            }

            let allLines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let offset = max(1, explicitOffset ?? 1)
            let limit = max(1, explicitLimit ?? Self.defaultLineLimit)
            let startIndex = min(offset - 1, allLines.count)
            let endIndex = min(startIndex + limit, allLines.count)
            let selected = Array(allLines[startIndex ..< endIndex])
            let usedDefaultWindow = explicitOffset == nil && explicitLimit == nil
            let fitsDefault = usedDefaultWindow && allLines.count <= Self.defaultLineLimit && !truncatedBytes
            let fitsExplicit = explicitLimit != nil && explicitOffset == nil
                && allLines.count <= (explicitLimit ?? 0) && !truncatedBytes

            var output = selected.joined(separator: "\n")
            if !fitsDefault, !fitsExplicit, startIndex < endIndex {
                output = "[Showing lines \(startIndex + 1)–\(endIndex) of \(allLines.count)]\n" + output
            }
            if truncatedBytes {
                output += "\n… (truncated at maxReadBytes)"
            }
            return output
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
}
