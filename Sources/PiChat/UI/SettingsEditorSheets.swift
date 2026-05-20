import PIChat
import SwiftUI

// MARK: - Provider Editor Sheet

struct ProviderEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let editing: ProviderProfile?

    @State private var name: String
    @State private var baseURL: String
    @State private var authToken: String
    @State private var isTesting = false
    @State private var testError: String?

    init(editing: ProviderProfile?, initialAuthToken: String) {
        self.editing = editing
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

                    if let error = testError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding(24)
            }
            .navigationTitle(editing == nil ? "Add Provider" : "Edit Provider")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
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
        }
        #if os(macOS)
        .frame(width: 460, height: 420)
        #endif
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
            try await appState.validateProvider(profile, authToken: trimmedAuthToken.isEmpty ? nil : trimmedAuthToken)
            appState.saveProviderProfile(profile, authToken: trimmedAuthToken)
            dismiss()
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

// MARK: - MCP Editor Sheet

struct MCPEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let server: MCPServer
    let onSave: (MCPServer) -> Void

    @State private var name: String
    @State private var url: String
    @State private var transport: MCPServer.Transport
    @State private var enabled: Bool
    @State private var isTesting = false
    @State private var testError: String?

    init(server: MCPServer, onSave: @escaping (MCPServer) -> Void) {
        self.server = server
        self.onSave = onSave
        _name = State(initialValue: server.name)
        _url = State(initialValue: server.url)
        _transport = State(initialValue: server.transport)
        _enabled = State(initialValue: server.enabled)
    }

    private var isNew: Bool {
        server.name.isEmpty
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedURL: String {
        url.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && !trimmedURL.isEmpty && !isTesting
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SettingsSurface(
                        title: "Server",
                        subtitle: "Give this MCP server a name and endpoint."
                    ) {
                        VStack(alignment: .leading, spacing: 14) {
                            labeledField(title: "Name") {
                                TextField("My MCP Server", text: $name)
                                    .textFieldStyle(.roundedBorder)
                                    .accessibilityIdentifier("settings.mcp.name")
                            }
                            labeledField(title: "URL / Command") {
                                TextField("https://mcp.example.com/sse", text: $url)
                                    .textFieldStyle(.roundedBorder)
                                    .autocorrectionDisabled()
                                    .accessibilityIdentifier("settings.mcp.url")
                            }
                        }
                    }

                    SettingsSurface(
                        title: "Transport",
                        subtitle: "How the client connects to the server."
                    ) {
                        Picker("Transport", selection: $transport) {
                            ForEach(MCPServer.Transport.allCases, id: \.self) { t in
                                Text(t == .httpSSE ? "HTTP / SSE" : "stdio").tag(t)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    SettingsSurface {
                        Toggle("Enabled", isOn: $enabled)
                    }

                    if let error = testError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding(24)
            }
            .navigationTitle(isNew ? "Add MCP Server" : "Edit MCP Server")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isTesting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isTesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(isNew ? "Add" : "Save") {
                            Task { await saveWithValidation() }
                        }
                        .disabled(!canSave)
                        .accessibilityIdentifier("settings.mcp.save")
                    }
                }
            }
        }
        #if os(macOS)
        .frame(width: 460, height: 420)
        #endif
    }

    private func saveWithValidation() async {
        isTesting = true
        testError = nil
        let updated = MCPServer(
            id: server.id,
            name: trimmedName,
            url: trimmedURL,
            transport: transport,
            enabled: enabled
        )
        do {
            _ = try await appState.validateMCPServer(updated)
            onSave(updated)
            dismiss()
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
