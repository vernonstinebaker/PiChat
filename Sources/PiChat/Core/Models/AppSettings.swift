import Foundation

public enum AppSettings {
    private static let additionalPathEntriesKey = "additionalPathEntries"
    private static let contextCompactionEnabledKey = "contextCompactionEnabled"
    private static let contextCompactionThresholdKey = "contextCompactionThreshold"

    public static var additionalPathEntries: [String] {
        get { UserDefaults.standard.stringArray(forKey: additionalPathEntriesKey) ?? [] }
        set { UserDefaults.standard.set(normalizedAdditionalPathEntries(newValue), forKey: additionalPathEntriesKey) }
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

    public static func normalizedAdditionalPathEntries(_ entries: [String]) -> [String] {
        entries.compactMap { entry in
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }
}
