import Foundation

public enum ProjectContext {
    public static func buildSystemPrompt(base: String, projectPath: String?) -> String {
        guard let path = projectPath else { return base }
        let normalizedPath = URL(fileURLWithPath: path).path
        return """
        \(base)

        Selected project folder: \(normalizedPath)
        Use this folder as the default project context unless the user says otherwise.
        """
    }
}
