import PIChat
import SwiftUI
#if os(macOS)
    import AppKit
#endif

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var serverURL: String = ""
    @State private var temperature: Double = 0.7
    @State private var maxTokens: Double = 8192
    @State private var colorScheme: String = "system"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            Divider()

            Form {
                Section("Server") {
                    TextField("Server URL", text: $serverURL)
                        .textFieldStyle(.roundedBorder)
                }

                Section("Generation") {
                    HStack(spacing: 12) {
                        Text("Temperature")
                            .frame(width: 100, alignment: .leading)
                        Slider(value: $temperature, in: 0 ... 2.0)
                        Text(String(format: "%.1f", temperature))
                            .font(.body.bold().monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }

                    HStack(spacing: 12) {
                        Text("Max Tokens")
                            .frame(width: 100, alignment: .leading)
                        Slider(value: $maxTokens, in: 256 ... 32768)
                            .onChange(of: maxTokens) { _, new in
                                let rounded = (Int(new) / 256) * 256
                                appState.maxTokens = max(256, rounded)
                                appState.saveSettings()
                            }
                        Text("\((Int(maxTokens) / 256) * 256)")
                            .font(.body.bold().monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                Section("Appearance") {
                    Picker("Color Scheme", selection: $colorScheme) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: colorScheme) { _, new in
                        UserDefaults.standard.set(new, forKey: "colorScheme")
                        applyColorScheme(new)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .onAppear {
            serverURL = appState.providerBaseURL
            temperature = appState.temperature
            maxTokens = Double(appState.maxTokens)
            colorScheme = UserDefaults.standard.string(forKey: "colorScheme") ?? "system"
        }
        .onChange(of: serverURL) { _, new in
            appState.providerBaseURL = new
            appState.saveSettings()
        }
        .onChange(of: temperature) { _, new in
            appState.temperature = new
            appState.saveSettings()
        }
    }
}

@MainActor
private func applyColorScheme(_ scheme: String) {
    switch scheme {
    case "light":
        NSApp.appearance = NSAppearance(named: .aqua)
    case "dark":
        NSApp.appearance = NSAppearance(named: .darkAqua)
    default:
        NSApp.appearance = nil
    }
}
