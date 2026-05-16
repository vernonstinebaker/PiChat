import Foundation

public enum ProjectContext {
    public static func buildSystemPrompt(base: String, projectPath: String?) -> String {
        guard let path = projectPath else { return base }
        let folderName = URL(fileURLWithPath: path).lastPathComponent
        let fileContext = listFiles(at: path, maxFiles: 20)
        let filesSection = fileContext.isEmpty ? "" : "\nProject files:\n\(fileContext)"
        return """
        \(base)

        Selected project folder: \(folderName)
        Use this folder as the default location for project files unless the user says otherwise.\(filesSection)
        """
    }

    public static func listFiles(at path: String, maxFiles: Int = 30) -> String {
        let fm = FileManager.default
        guard
            let enumerator = fm.enumerator(
                at: URL(fileURLWithPath: path),
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { return "" }

        var files: [String] = []
        for case let url as URL in enumerator {
            guard files.count < maxFiles else { break }
            if let isDir = try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory, isDir { continue }
            let relative = url.path.replacingOccurrences(of: path + "/", with: "")
            files.append(relative)
        }

        return files.sorted().map { "- \($0)" }.joined(separator: "\n")
    }
}
