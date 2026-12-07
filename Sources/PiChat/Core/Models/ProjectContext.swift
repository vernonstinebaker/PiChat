import Foundation

public enum ProjectContext {
    public static func buildSystemPrompt(
        base: String,
        projectPath: String?,
        guidance: String = ""
    ) -> String {
        RuntimeDescription(base: base, projectPath: projectPath, guidance: guidance).rendered()
    }
}
