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
}
