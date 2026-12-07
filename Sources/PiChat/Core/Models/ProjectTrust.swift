import Foundation

/// Project-level trust gate for repository content such as `AGENTS.md`.
/// Trust is keyed by canonical path and never inherited by children or parents.
public enum ProjectTrust {
    public static func canonicalPath(for url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    public static func isTrusted(_ url: URL, in trustedPaths: [String]) -> Bool {
        let target = canonicalPath(for: url)
        return trustedPaths.contains { trusted in
            canonicalPath(for: URL(fileURLWithPath: trusted)) == target
        }
    }
}
