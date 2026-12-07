import Foundation

public enum AppSettings {
    private static let additionalPathEntriesKey = "additionalPathEntries"
    private static let contextCompactionEnabledKey = "contextCompactionEnabled"
    private static let contextCompactionThresholdKey = "contextCompactionThreshold"
    private static let trustedProjectPathsKey = "trustedProjectPaths"
    private static let contextMeterEnabledKey = "contextMeterEnabled"

    public static var additionalPathEntries: [String] {
        get { UserDefaults.standard.stringArray(forKey: additionalPathEntriesKey) ?? [] }
        set { UserDefaults.standard.set(normalizedAdditionalPathEntries(newValue), forKey: additionalPathEntriesKey) }
    }

    /// Canonical project paths the user has trusted to contribute instructions.
    /// Empty by default: repository content is untrusted until explicitly allowed.
    public static var trustedProjectPaths: [String] {
        get { trustedProjectPaths(in: .standard) }
        set { setTrustedProjectPaths(newValue, in: .standard) }
    }

    public static func trustedProjectPaths(in defaults: UserDefaults) -> [String] {
        defaults.stringArray(forKey: trustedProjectPathsKey) ?? []
    }

    public static func setTrustedProjectPaths(_ paths: [String], in defaults: UserDefaults) {
        defaults.set(normalizedTrustedProjectPaths(paths), forKey: trustedProjectPathsKey)
    }

    /// App-level default for auto-compaction of long conversations. The
    /// per-chat toggle (ChatSettingsSheet) overrides this per session.
    public static var contextCompactionEnabled: Bool {
        get { UserDefaults.standard.object(forKey: contextCompactionEnabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: contextCompactionEnabledKey) }
    }

    /// Fraction of the model context window at which compaction triggers.
    /// Clamped to the Settings slider range [0.5, 0.95]; default 0.85.
    public static var contextCompactionThreshold: Double {
        get { UserDefaults.standard.object(forKey: contextCompactionThresholdKey) as? Double ?? 0.85 }
        set { UserDefaults.standard.set(min(0.95, max(0.5, newValue)), forKey: contextCompactionThresholdKey) }
    }

    /// Whether requests carry the model-facing context meter line.
    public static var contextMeterEnabled: Bool {
        get { UserDefaults.standard.object(forKey: contextMeterEnabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: contextMeterEnabledKey) }
    }

    public static func normalizedAdditionalPathEntries(_ entries: [String]) -> [String] {
        entries.compactMap { entry in
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    public static func normalizedTrustedProjectPaths(_ paths: [String]) -> [String] {
        let trimmed = paths.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return Array(Set(trimmed.filter { !$0.isEmpty })).sorted()
    }
}
