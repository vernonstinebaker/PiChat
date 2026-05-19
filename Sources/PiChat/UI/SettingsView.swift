import PIChat
import SwiftUI
#if os(macOS)
    import AppKit
#endif

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var requestTimeout: Double = 60.0
    @State private var colorScheme: String = "system"
    @State private var selectedProviderID: String = ""
    @State private var draftName: String = ""
    @State private var draftBaseURL: String = ""
    @State private var draftAuthToken: String = ""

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
                providerSection
                serverSection
                appearanceSection
            }
            .formStyle(.grouped)
            .frame(width: 420)
            .accessibilityIdentifier("settings.root")
            .onAppear { loadFromAppState() }
            .onDisappear { applySettings() }
        }
    #else
        private var iOSSettingsBody: some View {
            NavigationStack {
                Form {
                    providerSection
                    serverSection
                    appearanceSection
                }
                .accessibilityIdentifier("settings.root")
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

    private var providerSection: some View {
        Section {
            Picker("Profile", selection: $selectedProviderID) {
                ForEach(appState.providerProfiles) { profile in
                    Text(profile.name).tag(profile.id)
                }
            }
            .accessibilityIdentifier("settings.provider.profile")
            .onChange(of: selectedProviderID) { _, newValue in
                loadDraft(for: newValue)
            }

            LabeledContent("Name") {
                TextField("Provider name", text: $draftName)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("settings.provider.name")
            }

            LabeledContent("Base URL") {
                TextField("https://example.com/v1", text: $draftBaseURL)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("settings.provider.baseURL")
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                #endif
                    .autocorrectionDisabled()
            }

            LabeledContent("API Key") {
                SecureField("Optional", text: $draftAuthToken)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("settings.provider.apiKey")
            }

            HStack {
                Button("New Profile") {
                    let profile = ProviderProfile(name: "New Provider", kind: .openAICompatible, baseURL: "")
                    appState.saveProviderProfile(profile, authToken: nil)
                    selectedProviderID = profile.id
                    loadDraft(for: profile.id)
                }
                .accessibilityIdentifier("settings.provider.new")

                Button("Delete") {
                    guard appState.deleteProviderProfile(selectedProviderID) else { return }
                    selectedProviderID = appState.selectedProviderProfileID
                    loadDraft(for: selectedProviderID)
                }
                .disabled(appState.providerProfiles.count <= 1)
                .accessibilityIdentifier("settings.provider.delete")

                Spacer()

                Button("Save Profile") {
                    saveDraftProvider()
                }
                .disabled(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("settings.provider.save")
            }
        } header: {
            Text("Providers")
        } footer: {
            Text("Provider profiles store connection details. API keys are saved securely outside normal settings data.")
        }
    }

    private var serverSection: some View {
        Section {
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
            Text("Request timeout applies to all configured providers.")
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
        requestTimeout = appState.requestTimeout
        colorScheme = UserDefaults.standard.string(forKey: "colorScheme") ?? "system"
        selectedProviderID = appState.selectedProviderProfileID.isEmpty
            ? appState.providerProfiles.first?.id ?? ""
            : appState.selectedProviderProfileID
        loadDraft(for: selectedProviderID)
    }

    private func applySettings() {
        saveDraftProvider()
        appState.requestTimeout = requestTimeout
        appState.saveSettings()
    }

    private func loadDraft(for providerID: String) {
        guard let profile = appState.providerProfiles.first(where: { $0.id == providerID }) else { return }
        draftName = profile.name
        draftBaseURL = profile.baseURL
        draftAuthToken = appState.authToken(for: profile.id) ?? ""
    }

    private func saveDraftProvider() {
        guard let existing = appState.providerProfiles.first(where: { $0.id == selectedProviderID }) else { return }
        let updated = ProviderProfile(
            id: existing.id,
            name: draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? existing.name : draftName,
            kind: existing.kind,
            baseURL: draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        appState.saveProviderProfile(updated, authToken: draftAuthToken.trimmingCharacters(in: .whitespacesAndNewlines))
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
