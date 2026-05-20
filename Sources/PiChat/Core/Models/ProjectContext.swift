import Foundation

public enum ProjectContext {
    public static func buildSystemPrompt(base: String, projectPath: String?) -> String {
        guard let path = projectPath else { return base }
        let normalizedPath = URL(fileURLWithPath: path).path
        return """
        \(base)

        Project folder: \(normalizedPath)
        All read, write, edit, and shell tools use this as the working directory. \
        Pass filenames relative to the project folder (e.g. "src/Foo.swift"), or use absolute paths.
        """
    }
}
