import PiChat
import SwiftUI

struct ProviderEditorSheet: View {
    @Environment(AppState.self) private var appState

    let editing: ProviderProfile?
    let onSave: (ProviderProfile, String?, ModelCatalog?) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @State private var baseURL: String
    @State private var authToken: String
    @State private var isTesting = false
    @State private var testError: String?

    init(
        editing: ProviderProfile?,
        initialAuthToken: String,
        onSave: @escaping (ProviderProfile, String?, ModelCatalog?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.editing = editing
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: editing?.name ?? "")
        _baseURL = State(initialValue: editing?.baseURL ?? "")
        _authToken = State(initialValue: initialAuthToken)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedBaseURL: String {
        baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedAuthToken: String {
        authToken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && !trimmedBaseURL.isEmpty && !isTesting
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    providerSection
                    authenticationSection
                    if let testError {
                        SettingsErrorNotice(message: testError)
                    }
                }
                .padding(24)
            }
            .navigationTitle(editing == nil ? "Add Provider" : "Edit Provider")
            .toolbar { toolbarContent }
        }
        .frame(width: 480)
    }

    private var providerSection: some View {
        SettingsSurface(
            title: "Provider",
            subtitle: "Give this connection a clear name and endpoint."
        ) {
            VStack(alignment: .leading, spacing: 14) {
                labeledField(title: "Name") {
                    TextField("OpenRouter", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("settings.provider.name")
                }

                labeledField(title: "Base URL") {
                    TextField("https://openrouter.ai/api/v1", text: $baseURL)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("settings.provider.baseURL")
                }
            }
        }
    }

    private var authenticationSection: some View {
        SettingsSurface(
            title: "Authentication",
            subtitle: "Stored securely outside normal settings data."
        ) {
            labeledField(title: "API Key") {
                SecureField("Optional", text: $authToken)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("settings.provider.apiKey")
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { onCancel() }
                .disabled(isTesting)
        }
        ToolbarItem(placement: .confirmationAction) {
            if isTesting {
                ProgressView().controlSize(.small)
            } else {
                Button(editing == nil ? "Add" : "Save") {
                    Task { await saveWithValidation() }
                }
                .disabled(!canSave)
                .accessibilityIdentifier("settings.provider.save")
            }
        }
    }

    private func saveWithValidation() async {
        isTesting = true
        testError = nil
        let profile = ProviderProfile(
            id: editing?.id ?? UUID().uuidString,
            name: trimmedName,
            kind: .openAICompatible,
            baseURL: trimmedBaseURL
        )
        do {
            let result = try await appState.validateProvider(
                profile,
                authToken: trimmedAuthToken.isEmpty ? nil : trimmedAuthToken
            )
            onSave(profile, trimmedAuthToken.isEmpty ? nil : trimmedAuthToken, result.catalog)
        } catch {
            testError = error.localizedDescription
        }
        isTesting = false
    }

    private func labeledField(title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
    }
}
