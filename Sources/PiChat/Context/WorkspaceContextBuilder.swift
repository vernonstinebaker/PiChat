import Foundation

// MARK: - Errors

public enum WorkspaceContextError: Error {
    case directoryNotFound(URL)
    case accessDenied(URL)
}

// MARK: - Workspace Context Builder

/// Builds a workspace-aware context string for injection into agent prompts.
/// Scans the project directory, respects .gitignore, and respects token budgets.
public struct WorkspaceContextBuilder {
    public let projectURL: URL
    public let maxTokens: Int
    public let fileExtensions: Set<String>

    /// Estimated characters per token for rough budgeting.
    private static let charsPerToken = 4

    public init(
        projectURL: URL,
        maxTokens: Int = 2_000,
        fileExtensions: Set<String> = [".swift", ".md", ".txt", ".yml", ".yaml", ".json", ".toml"]
    ) {
        self.projectURL = projectURL
        self.maxTokens = maxTokens
        self.fileExtensions = fileExtensions
    }

    /// Build a context string from the workspace.
    public func build() throws -> String {
        guard FileManager.default.fileExists(atPath: projectURL.path) else {
            throw WorkspaceContextError.directoryNotFound(projectURL)
        }

        let gitignorePatterns = try loadGitignorePatterns()
        let fileURLs = try scanFiles(gitignorePatterns: gitignorePatterns)

        guard !fileURLs.isEmpty else {
            return "No relevant files found in workspace."
        }

        let parts = try fileURLs.map { url -> String in
            let relativePath = url.path.replacingOccurrences(of: projectURL.path + "/", with: "")
            let content = try String(contentsOf: url, encoding: .utf8)
            let truncated = String(content.prefix(500))
            return "### \(relativePath)\n\n\(truncated)\(content.count > 500 ? "\n... (truncated)" : "")"
        }

        let fullContext = parts.joined(separator: "\n\n")
        return truncateToTokenBudget(fullContext)
    }

    // MARK: - Private

    private func loadGitignorePatterns() throws -> [String] {
        let gitignoreURL = projectURL.appendingPathComponent(".gitignore")
        guard FileManager.default.fileExists(atPath: gitignoreURL.path) else {
            return []
        }
        let content = try String(contentsOf: gitignoreURL, encoding: .utf8)
        return content
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    private func scanFiles(gitignorePatterns: [String]) throws -> [URL] {
        var files: [URL] = []
        let enumerator = FileManager.default.enumerator(
            at: projectURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        while let fileURL = enumerator?.nextObject() as? URL {
            let relativePath = fileURL.path.replacingOccurrences(of: projectURL.path + "/", with: "")

            // Skip gitignored files
            if isGitignored(relativePath, patterns: gitignorePatterns) {
                continue
            }

            // Skip directories
            let resourceValues = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard resourceValues?.isRegularFile == true else { continue }

            // Filter by extension
            let ext = fileURL.pathExtension
            if fileExtensions.contains(".\(ext)") || fileExtensions.isEmpty {
                files.append(fileURL)
            }
        }

        // Prioritize key files
        let keyFiles = ["README.md", "README.txt", "Package.swift", "project.yml", "AGENTS.md"]
        let sorted = files.sorted { a, b in
            let aName = a.lastPathComponent
            let bName = b.lastPathComponent
            let aPriority = keyFiles.firstIndex(of: aName) ?? Int.max
            let bPriority = keyFiles.firstIndex(of: bName) ?? Int.max
            return aPriority < bPriority
        }

        return sorted
    }

    private func isGitignored(_ path: String, patterns: [String]) -> Bool {
        for pattern in patterns {
            if path.hasSuffix(pattern) || path.contains("/\(pattern)/") {
                return true
            }
        }
        return false
    }

    private func truncateToTokenBudget(_ context: String) -> String {
        let maxChars = maxTokens * WorkspaceContextBuilder.charsPerToken
        if context.count <= maxChars {
            return context
        }
        let truncationMessage = "\n\n[Context truncated to fit token budget]"
        let available = maxChars - truncationMessage.count
        guard available > 0 else { return context.prefix(maxChars).description }
        return context.prefix(available) + truncationMessage
    }
}
