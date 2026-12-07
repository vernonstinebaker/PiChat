import Foundation

/// Stable, model-facing description of the runtime: platform, capability
/// summary, and the project folder when one is configured. Dynamic facts
/// (context size, usage, turn index) belong to `ContextMeter` instead.
public struct RuntimeDescription: Sendable, Equatable {
    public var base: String
    public var platform: String
    public var projectPath: String?
    public var guidance: String

    public init(
        base: String,
        platform: String = RuntimeDescription.currentPlatform,
        projectPath: String? = nil,
        guidance: String = ""
    ) {
        self.base = base
        self.platform = platform
        self.projectPath = projectPath
        self.guidance = guidance
    }

    /// `macOS <major>.<minor>` for the host process.
    public static var currentPlatform: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(version.majorVersion).\(version.minorVersion)"
    }

    public func rendered() -> String {
        var lines = [
            base,
            "",
            "Runtime: PiChat agent on \(platform) · tools: file and shell tools, plus MCP tools exposed on demand.",
            "Workflow is model-decided; no fixed workflow is imposed."
        ]
        if let projectPath {
            let normalizedPath = URL(fileURLWithPath: projectPath).path
            lines.append(
                """
                Project folder: \(normalizedPath)
                All read, write, edit, and shell tools use this as the working directory. \
                Pass filenames relative to the project folder (e.g. "src/Foo.swift"), or use absolute paths.
                """
            )
        }
        if !guidance.isEmpty {
            lines.append(guidance)
        }
        return lines.joined(separator: "\n")
    }
}
