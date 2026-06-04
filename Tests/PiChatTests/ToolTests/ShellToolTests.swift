import Foundation
@testable import PIChat
import Testing

struct ShellToolTests {
    @Test func pathAugmentationPrependsUserEntries() {
        let existing = ["PATH": "/usr/bin:/bin"]
        let augmented = ShellTool.buildEnvironment(
            existing: existing,
            additionalPathEntries: ["/opt/homebrew/bin", "$HOME/bin"]
        )
        #expect(augmented["PATH"] == "/opt/homebrew/bin:$HOME/bin:/usr/bin:/bin")
    }

    @Test func pathAugmentationHandlesEmptyAdditionalPaths() {
        let existing = ["PATH": "/usr/bin:/bin"]
        let augmented = ShellTool.buildEnvironment(
            existing: existing,
            additionalPathEntries: []
        )
        #expect(augmented["PATH"] == "/usr/bin:/bin")
    }

    @Test func pathAugmentationHandlesMissingPATH() {
        let existing: [String: String] = [:]
        let augmented = ShellTool.buildEnvironment(
            existing: existing,
            additionalPathEntries: ["/usr/local/bin"]
        )
        #expect(augmented["PATH"] == "/usr/local/bin:/usr/bin:/bin")
    }
}
