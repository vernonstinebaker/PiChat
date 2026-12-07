import Foundation

public enum ProjectContext {
    public static func buildSystemPrompt(base: String, projectPath: String?) -> String {
        RuntimeDescription(base: base, projectPath: projectPath).rendered()
    }
}
