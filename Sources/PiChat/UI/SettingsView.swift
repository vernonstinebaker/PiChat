import PIChat
import SwiftUI
#if os(macOS)
    import AppKit
#endif

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var serverURL: String = ""
    @State private var requestTimeout: Double = 60.0
    @State private var colorScheme: String = "system"

    var body: some View {
        #if os(macOS)
            macSettingsBody
        #else
            iOSSettingsBody
        #endif
    }

    #if os(macOS)
        private var macSettingsBody: some View {
            Form {
                serverSection
                appearanceSection
            }
            .formStyle(.grouped)
            .frame(width: 420)
            .onAppear { loadFromAppState() }
            .onDisappear { applySettings() }
        }
    #else
        private var iOSSettingsBody: some View {
            NavigationStack {
                Form {
                    serverSection
                    appearanceSection
                }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            applySettings()
                            dismiss()
                        }
                    }
                }
                .onAppear { loadFromAppState() }
            }
        }
    #endif

    // MARK: - Sections

    private var serverSection: some View {
        Section {
            LabeledContent("URL") {
                TextField("http://127.0.0.1:5801", text: $serverURL)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                #endif
                    .autocorrectionDisabled()
            }
            LabeledContent("Timeout") {
                HStack(spacing: 8) {
                    Slider(value: $requestTimeout, in: 10 ... 600, step: 10)
                    Text("\(Int(requestTimeout))s")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 48, alignment: .trailing)
                }
            }
        } header: {
            Text("Network")
        } footer: {
            Text("The base URL of your OpenAI-compatible inference server and the request timeout interval.")
        }
    }

    private var appearanceSection: some View {
        Section {
            Picker("Color Scheme", selection: $colorScheme) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            #if os(macOS)
            .pickerStyle(.inline)
            #endif
            .onChange(of: colorScheme) { _, new in
                UserDefaults.standard.set(new, forKey: "colorScheme")
                applyColorScheme(new)
            }
        } header: {
            Text("Appearance")
        }
    }

    // MARK: - Helpers

    private func loadFromAppState() {
        serverURL = appState.providerBaseURL
        requestTimeout = appState.requestTimeout
        colorScheme = UserDefaults.standard.string(forKey: "colorScheme") ?? "system"
    }

    private func applySettings() {
        appState.providerBaseURL = serverURL
        appState.requestTimeout = requestTimeout
        appState.saveSettings()
    }
}

@MainActor
private func applyColorScheme(_ scheme: String) {
    switch scheme {
    case "light":
        #if os(macOS)
            NSApp.appearance = NSAppearance(named: .aqua)
        #endif
    case "dark":
        #if os(macOS)
            NSApp.appearance = NSAppearance(named: .darkAqua)
        #endif
    default:
        #if os(macOS)
            NSApp.appearance = nil
        #endif
    }
}
