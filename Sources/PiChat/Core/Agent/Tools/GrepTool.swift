import Foundation

public struct GrepTool: Tool {
    public static let maxMatches = 200
    public static let maxOutputBytes = 64 * 1024
    public static let maxFileBytes = 1_000_000

    let workingDirectory: String?

    public let definition = ToolDefinition(
        name: "grep",
        description: "Search file contents with a regex. Returns matching lines with file:line prefixes.",
        inputSchema: [
            "type": "object",
            "properties": [
                "pattern": [
                    "type": "string",
                    "description": "Regular expression"
                ],
                "path": [
                    "type": "string",
                    "description": "File or directory, relative to the project folder"
                ],
                "glob": [
                    "type": "string",
                    "description": "Optional filename glob, e.g. *.swift"
                ]
            ],
            "required": ["pattern"]
        ]
    )

    public init(workingDirectory: String? = nil) {
        self.workingDirectory = workingDirectory
    }

    public func execute(_ toolCall: ToolCall) async throws -> String {
        let args = parseArgs(toolCall.argumentsJSON)
        guard let pattern = args["pattern"] as? String, !pattern.isEmpty else {
            return "Error: missing required argument 'pattern'"
        }

        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: pattern)
        } catch {
            return "Error: invalid regular expression: \(error.localizedDescription)"
        }

        let root = resolved(path: (args["path"] as? String) ?? workingDirectory ?? ".")
        let glob = args["glob"] as? String
        var hits: [String] = []
        var truncated = false
        var outputBytes = 0

        enumerateFiles(at: root) { fileURL, relative in
            if truncated {
                return
            }
            if let glob, !matchesGlob(glob, filename: fileURL.lastPathComponent) {
                return
            }
            guard
                let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
                let size = attrs[.size] as? NSNumber,
                size.intValue <= Self.maxFileBytes else { return }
            guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return }

            for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let lineText = String(line)
                let range = NSRange(lineText.startIndex..., in: lineText)
                guard regex.firstMatch(in: lineText, range: range) != nil else { continue }
                let hit = "\(relative):\(index + 1): \(lineText)"
                let extra = hit.utf8.count + 1
                if hits.count >= Self.maxMatches || outputBytes + extra > Self.maxOutputBytes {
                    truncated = true
                    break
                }
                hits.append(hit)
                outputBytes += extra
            }
        }

        if hits.isEmpty {
            return truncated ? "… (truncated)" : "(no matches)"
        }
        var output = hits.joined(separator: "\n")
        if truncated {
            output += "\n… (truncated)"
        }
        return output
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

    private func enumerateFiles(at root: URL, visit: (URL, String) -> Void) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) else {
            return
        }
        if !isDirectory.boolValue {
            visit(root, root.lastPathComponent)
            return
        }

        let skipNames: Set = [".git", ".build", "DerivedData"]
        guard
            let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return }

        for case let fileURL as URL in enumerator {
            if skipNames.contains(fileURL.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            if fileURL.path.contains(".xcuserstate") {
                enumerator.skipDescendants()
                continue
            }
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
            if values?.isDirectory == true {
                continue
            }
            guard values?.isRegularFile == true else { continue }
            let relative = fileURL.path.replacingOccurrences(of: root.path + "/", with: "")
            visit(fileURL, relative)
        }
    }

    private func matchesGlob(_ glob: String, filename: String) -> Bool {
        let pattern = NSRegularExpression.escapedPattern(for: glob)
            .replacingOccurrences(of: "\\*", with: ".*")
            .replacingOccurrences(of: "\\?", with: ".")
        let regex = try? NSRegularExpression(pattern: "^\(pattern)$")
        let range = NSRange(filename.startIndex..., in: filename)
        return regex?.firstMatch(in: filename, range: range) != nil
    }

    private func parseArgs(_ json: String) -> [String: Any] {
        guard let data = json.data(using: .utf8) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
