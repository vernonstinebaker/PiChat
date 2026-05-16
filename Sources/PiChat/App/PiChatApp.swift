import PIChat
import SwiftUI

@main
public struct PiChatApp: App {
    @State private var appState = AppState()

    public init() {}

    public var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appState)
                .onAppear {
                    applyStoredColorScheme()
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 900, height: 600)

        #if os(macOS)
            Settings {
                SettingsView()
                    .environment(appState)
            }
        #endif
    }

    private func applyStoredColorScheme() {
        let scheme = UserDefaults.standard.string(forKey: "colorScheme") ?? "system"
        switch scheme {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}
