import Foundation

public enum AppSettings {
    private static let additionalPathEntriesKey = "additionalPathEntries"

    public static var additionalPathEntries: [String] {
        get { UserDefaults.standard.stringArray(forKey: additionalPathEntriesKey) ?? [] }
        set { UserDefaults.standard.set(normalizedAdditionalPathEntries(newValue), forKey: additionalPathEntriesKey) }
    }

    public static func normalizedAdditionalPathEntries(_ entries: [String]) -> [String] {
        entries.compactMap { entry in
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }
}
