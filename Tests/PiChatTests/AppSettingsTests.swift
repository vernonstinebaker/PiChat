import PiChat
import Testing

struct AppSettingsTests {
    @Test func `additional path entries are trimmed and blanks are discarded`() {
        let entries = AppSettings.normalizedAdditionalPathEntries([
            " /opt/homebrew/bin ",
            "",
            "   ",
            "/usr/local/bin"
        ])

        #expect(entries == ["/opt/homebrew/bin", "/usr/local/bin"])
    }

    @Test func `trusted project paths round trip normalized and deduplicated`() {
        let original = AppSettings.trustedProjectPaths
        defer { AppSettings.trustedProjectPaths = original }

        AppSettings.trustedProjectPaths = []
        #expect(AppSettings.trustedProjectPaths.isEmpty)

        AppSettings.trustedProjectPaths = [" /tmp/a ", "/tmp/a", "/tmp/b"]
        #expect(AppSettings.trustedProjectPaths == ["/tmp/a", "/tmp/b"])
    }

    @Test func `compaction settings round trip and clamp`() {
        let originalEnabled = AppSettings.contextCompactionEnabled
        let originalThreshold = AppSettings.contextCompactionThreshold
        defer {
            AppSettings.contextCompactionEnabled = originalEnabled
            AppSettings.contextCompactionThreshold = originalThreshold
        }

        AppSettings.contextCompactionEnabled = false
        AppSettings.contextCompactionThreshold = 0.7
        #expect(!AppSettings.contextCompactionEnabled)
        #expect(AppSettings.contextCompactionThreshold == 0.7)

        AppSettings.contextCompactionThreshold = 1.5
        #expect(AppSettings.contextCompactionThreshold == 0.95)
        AppSettings.contextCompactionThreshold = 0.1
        #expect(AppSettings.contextCompactionThreshold == 0.5)
    }
}
