import PiChat
import SwiftUI

// MARK: - Provider Editor Sheet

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
                        .background {
                            Color.red.opacity(0.08)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                .padding(24)
            }
            .navigationTitle(editing == nil ? "Add Provider" : "Edit Provider")
            .toolbar {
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
        }
        .frame(width: 480)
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

// MARK: - MCP Editor Sheet

struct MCPEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let server: MCPServer
    let onSave: (MCPServer) -> Void

    @State private var name: String
    @State private var transport: MCPServer.Transport
    @State private var enabled: Bool
    // HTTP fields
    @State private var url: String
    @State private var headerEntries: [MCPFormEntry]
    // stdio fields
    @State private var command: String
    @State private var argumentEntries: [MCPFormEntry]
    // common
    @State private var toolPrefix: String
    @State private var envEntries: [MCPFormEntry]
    // state
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var isTesting = false
    @State private var testResult: MCPTestResult?
    @State private var testSucceeded = false

    init(server: MCPServer, onSave: @escaping (MCPServer) -> Void) {
        self.server = server
        self.onSave = onSave
        _name = State(initialValue: server.name)
        _enabled = State(initialValue: server.enabled)
        _toolPrefix = State(initialValue: server.toolPrefix)
        switch server.transportConfig {
        case let .http(serverURL, serverHeaders):
            _transport = State(initialValue: .httpSSE)
            _url = State(initialValue: serverURL)
            _headerEntries = State(
                initialValue: serverHeaders.sorted { $0.key < $1.key }
                    .map { MCPFormEntry(key: $0.key, value: $0.value) }
            )
            _command = State(initialValue: "")
            _argumentEntries = State(initialValue: [])
            _envEntries = State(initialValue: [])
        case let .stdio(serverCommand, serverArguments, serverEnvironment):
            _transport = State(initialValue: .stdio)
            _url = State(initialValue: "")
            _headerEntries = State(initialValue: [])
            _command = State(initialValue: serverCommand)
            _argumentEntries = State(
                initialValue: serverArguments.map { MCPFormEntry(key: "", value: $0) }
            )
            _envEntries = State(
                initialValue: serverEnvironment.sorted { $0.key < $1.key }
                    .map { MCPFormEntry(key: $0.key, value: $0.value) }
            )
        }
        _testSucceeded = State(initialValue: !server.name.isEmpty)
    }

    private var isNew: Bool {
        server.name.isEmpty
    }

    private var isValid: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch transport {
        case .stdio: return !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .httpSSE: return !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private var canSave: Bool {
        isValid && testSucceeded
    }

    private var toolPrefixPlaceholder: String {
        MCPServer.sanitizedToolPrefix(name.isEmpty ? "server" : name)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // SERVER section
                    MCPSubsection(label: "Server") {
                        VStack(alignment: .leading, spacing: 12) {
                            MCPField(label: "Name") {
                                TextField(
                                    "",
                                    text: $name,
                                    prompt: Text("server-name").foregroundStyle(.tertiary)
                                )
                                .textFieldStyle(.roundedBorder)
                                .accessibilityIdentifier("settings.mcp.name")
                            }
                            MCPField(label: "Transport") {
                                Picker("", selection: $transport) {
                                    Text("stdio").tag(MCPServer.Transport.stdio)
                                    Text("HTTP").tag(MCPServer.Transport.httpSSE)
                                }
                                .labelsHidden()
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            HStack {
                                Text("Enabled")
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                Toggle("", isOn: $enabled)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                            }
                        }
                    }

                    MCPDivider()

                    // Transport-conditional section
                    if transport == .stdio {
                        MCPSubsection(label: "Stdio") {
                            VStack(alignment: .leading, spacing: 12) {
                                MCPField(label: "Command") {
                                    TextField(
                                        "",
                                        text: $command,
                                        prompt: Text("~/bin/server-name").foregroundStyle(.tertiary)
                                    )
                                    .textFieldStyle(.roundedBorder)
                                    .autocorrectionDisabled()
                                    .accessibilityIdentifier("settings.mcp.command")
                                }

                                ForEach($argumentEntries) { $entry in
                                    HStack(spacing: 8) {
                                        TextField(
                                            "",
                                            text: $entry.value,
                                            prompt: Text("argument").foregroundStyle(.tertiary)
                                        )
                                        .textFieldStyle(.roundedBorder)
                                        .autocorrectionDisabled()
                                        Button {
                                            argumentEntries.removeAll { $0.id == entry.id }
                                        } label: {
                                            Image(systemName: "minus.circle.fill")
                                                .foregroundStyle(.red)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                Button {
                                    argumentEntries.append(MCPFormEntry(key: "", value: ""))
                                } label: {
                                    Label("Add Argument", systemImage: "plus.circle")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                    } else {
                        MCPSubsection(label: "HTTP") {
                            VStack(alignment: .leading, spacing: 12) {
                                MCPField(label: "URL") {
                                    TextField(
                                        "",
                                        text: $url,
                                        prompt: Text("http://host:8931/mcp").foregroundStyle(.tertiary)
                                    )
                                    .textFieldStyle(.roundedBorder)
                                    .autocorrectionDisabled()
                                    .accessibilityIdentifier("settings.mcp.url")
                                }

                                ForEach($headerEntries) { $entry in
                                    MCPKeyValueRow(
                                        key: $entry.key,
                                        value: $entry.value,
                                        keyPlaceholder: "Header-Name",
                                        valuePlaceholder: "value",
                                        separator: ":"
                                    ) { headerEntries.removeAll { $0.id == entry.id } }
                                }

                                Button {
                                    headerEntries.append(MCPFormEntry(key: "", value: ""))
                                } label: {
                                    Label("Add Header", systemImage: "plus.circle")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                    }

                    MCPDivider()

                    // OPTIONS section
                    MCPSubsection(label: "Options") {
                        VStack(alignment: .leading, spacing: 12) {
                            MCPField(label: "Tool Prefix") {
                                TextField(
                                    "",
                                    text: $toolPrefix,
                                    prompt: Text(toolPrefixPlaceholder).foregroundStyle(.tertiary)
                                )
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("settings.mcp.toolPrefix")
                            }

                            ForEach($envEntries) { $entry in
                                MCPKeyValueRow(
                                    key: $entry.key,
                                    value: $entry.value,
                                    keyPlaceholder: "VARIABLE_NAME",
                                    valuePlaceholder: "value",
                                    separator: "="
                                ) { envEntries.removeAll { $0.id == entry.id } }
                            }

                            Button {
                                envEntries.append(MCPFormEntry(key: "", value: ""))
                            } label: {
                                Label("Add Env Variable", systemImage: "plus.circle")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)

                            Text(
                                "Tool prefix namespaces tool names. Leave empty to use the server name. " +
                                    "Env variables are passed to the MCP process."
                            )
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        }
                    }

                    // Test Connection button
                    MCPDivider()

                    MCPSubsection(label: "Connection Test") {
                        VStack(alignment: .leading, spacing: 12) {
                            Button {
                                isTesting = true
                                testResult = nil
                                Task { await testConnection() }
                            } label: {
                                if isTesting {
                                    HStack(spacing: 8) {
                                        ProgressView().controlSize(.small)
                                        Text("Testing…")
                                    }
                                } else {
                                    Label("Test Connection", systemImage: "bolt")
                                }
                            }
                            .disabled(!isValid || isTesting)
                            .accessibilityIdentifier("settings.mcp.test")

                            if let result = testResult {
                                HStack(spacing: 8) {
                                    Image(
                                        systemName: result.isSuccess
                                            ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                                    )
                                    .foregroundStyle(result.isSuccess ? .green : .red)
                                    Text(result.message)
                                        .font(.footnote)
                                        .foregroundStyle(result.isSuccess ? .green : .red)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    (result.isSuccess ? Color.green : Color.red).opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                                .accessibilityLabel(
                                    result.isSuccess ? "MCP connection success" : "MCP connection failure"
                                )
                                .accessibilityValue(result.message)
                                .accessibilityIdentifier("settings.mcp.test.result")
                            }
                        }
                    }

                    if let error = saveError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background {
                            Color.red.opacity(0.08)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                .onChange(of: name) { _, _ in resetTest() }
                .onChange(of: transport) { _, _ in resetTest() }
                .onChange(of: command) { _, _ in resetTest() }
                .onChange(of: url) { _, _ in resetTest() }
                .onChange(of: argumentEntries) { _, _ in resetTest() }
                .onChange(of: envEntries) { _, _ in resetTest() }
                .onChange(of: headerEntries) { _, _ in resetTest() }
                .onChange(of: toolPrefix) { _, _ in resetTest() }
                .padding(24)
            }
            .navigationTitle(isNew ? "Add MCP Server" : "Edit MCP Server")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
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
        .frame(width: 480)
    }

    private func buildServer() -> MCPServer {
        let trimName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPrefix = toolPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let envDict = normalizedDictionary(from: envEntries).dictionary
        let headersDict = normalizedDictionary(from: headerEntries).dictionary
        let argsList = argumentEntries
            .map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let config: MCPTransportConfig = switch transport {
        case .stdio:
            .stdio(
                command: command.trimmingCharacters(in: .whitespacesAndNewlines),
                arguments: argsList,
                environment: envDict
            )
        case .httpSSE:
            .http(url: url.trimmingCharacters(in: .whitespacesAndNewlines), headers: headersDict)
        }
        return MCPServer(
            id: server.id,
            name: trimName,
            transportConfig: config,
            enabled: enabled,
            toolPrefix: resolvedPrefix
        )
    }

    private func testConnection() async {
        guard validateUniqueKeys() else {
            isTesting = false
            return
        }
        let candidate = buildServer()
        do {
            let tools = try await appState.mcpService.validateMCPServer(candidate)
            testResult = MCPTestResult(
                isSuccess: true,
                message: tools.isEmpty
                    ? "Connected successfully"
                    : "Connected — \(tools.count) tool(s) found"
            )
            testSucceeded = true
        } catch {
            testResult = MCPTestResult(isSuccess: false, message: error.localizedDescription)
            testSucceeded = false
        }
        isTesting = false
    }

    private func resetTest() {
        testResult = nil
        testSucceeded = false
    }

    private func saveWithValidation() async {
        isSaving = true
        saveError = nil
        guard validateUniqueKeys() else {
            isSaving = false
            return
        }
        let updated = buildServer()
        do {
            _ = try await appState.mcpService.validateMCPServer(updated)
            onSave(updated)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
        isSaving = false
    }

    private func normalizedDictionary(from entries: [MCPFormEntry]) -> MCPKeyValueNormalizationResult {
        MCPServer.normalizedKeyValueDictionary(entries.map { MCPKeyValueEntry(key: $0.key, value: $0.value) })
    }

    private func validateUniqueKeys() -> Bool {
        let duplicateHeaders = normalizedDictionary(from: headerEntries).duplicateKeys
        let duplicateEnv = normalizedDictionary(from: envEntries).duplicateKeys
        if duplicateHeaders.isEmpty, duplicateEnv.isEmpty {
            return true
        }

        let messages = [
            duplicateHeaders.isEmpty ? nil : "Duplicate header keys: \(duplicateHeaders.joined(separator: ", "))",
            duplicateEnv.isEmpty ? nil : "Duplicate environment keys: \(duplicateEnv.joined(separator: ", "))"
        ].compactMap(\.self)
        let message = messages.joined(separator: "\n")
        saveError = message
        testResult = MCPTestResult(isSuccess: false, message: message)
        testSucceeded = false
        return false
    }
}

// MARK: - Test Result

private struct MCPTestResult {
    let isSuccess: Bool
    let message: String
}

// MARK: - Private form helpers

private struct MCPFormEntry: Identifiable, Equatable {
    var id = UUID()
    var key: String
    var value: String
}

private struct MCPSubsection<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 4, height: 14)
                Text(label.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .tracking(0.55)
            }
            content
                .padding(.leading, 11)
        }
    }
}

private struct MCPField<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            content
        }
    }
}

private struct MCPDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
    }
}

private struct MCPKeyValueRow: View {
    @Binding var key: String
    @Binding var value: String
    let keyPlaceholder: String
    let valuePlaceholder: String
    let separator: String
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField(
                "",
                text: $key,
                prompt: Text(keyPlaceholder).foregroundStyle(.tertiary)
            )
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            Text(separator)
                .foregroundStyle(.secondary)
                .font(.system(size: 13, weight: .medium))
            TextField(
                "",
                text: $value,
                prompt: Text(valuePlaceholder).foregroundStyle(.tertiary)
            )
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            Button(action: onRemove) {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
        }
    }
}
