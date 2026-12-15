import Foundation
@testable import PiChat
import Testing

/// AppState must not fire network refreshes when constructed from tests:
/// uncontrolled `.shared`-session tasks raced test-driven refreshes and
/// reached real endpoints.
struct AppStateAutoRefreshTests {
    @MainActor
    @Test func `autoRefresh disabled skips mcp and catalog refresh`() async throws {
        let suiteName = "pichat-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sessionDir = isolatedSessionDirectory()
        defer { try? FileManager.default.removeItem(at: sessionDir) }

        let state = AppState(
            defaults: defaults,
            sessionDirectory: sessionDir,
            autoRefreshMCP: false
        )
        state.mcpService.mcpServers = [
            MCPServer(
                id: "s1",
                name: "Never",
                transportConfig: .http(url: "http://127.0.0.1:1", headers: [:]),
                enabled: true
            )
        ]

        try await Task.sleep(nanoseconds: 200_000_000)

        #expect(state.mcpService.mcpToolRevision == 0)
        #expect(state.mcpService.mcpServerHealth["s1"] == nil)
    }
}
