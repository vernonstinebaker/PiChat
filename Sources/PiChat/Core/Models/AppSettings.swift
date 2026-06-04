import Foundation

public enum AppSettings {
    private static let additionalPathEntriesKey = "additionalPathEntries"

    public static var additionalPathEntries: [String] {
        get { UserDefaults.standard.stringArray(forKey: additionalPathEntriesKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: additionalPathEntriesKey) }
    }
}
