import Foundation

public enum ProjectContext {
    public static func buildSystemPrompt(base: String, projectPath: String?) -> String {
        guard let path = projectPath else { return base }
        let normalizedPath = URL(fileURLWithPath: path).path
        var result = """
        \(base)

        Project folder: \(normalizedPath)
        All read, write, edit, and shell tools use this as the working directory. \
        Pass filenames relative to the project folder (e.g. "src/Foo.swift"), or use absolute paths.
        """
        var isDirectory: ObjCBool = false
        if
            FileManager.default.fileExists(atPath: normalizedPath, isDirectory: &isDirectory),
            isDirectory.boolValue
        {
            let builder = WorkspaceContextBuilder(
                projectURL: URL(fileURLWithPath: normalizedPath),
                maxTokens: 500
            )
            if let context = try? builder.build() {
                result += "\n\n\(context)"
            }
        }
        return result
    }
}
