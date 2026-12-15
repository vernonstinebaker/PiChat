import Observation
import PiChat
import SwiftUI

@MainActor
@Observable
final class MCPEditorFormModel {
    let serverID: String
    let isNew: Bool
    var name: String
    var transport: MCPServer.Transport
    var enabled: Bool
    var url: String
    var headerEntries: [MCPFormEntry]
    var command: String
    var argumentEntries: [MCPFormEntry]
    var toolPrefix: String
    var envEntries: [MCPFormEntry]
    var isSaving = false
    var saveError: String?
    var isTesting = false
    var testResult: MCPTestResult?
    var testSucceeded: Bool

    init(server: MCPServer) {
        serverID = server.id
        isNew = server.name.isEmpty
        name = server.name
        enabled = server.enabled
        toolPrefix = server.toolPrefix
        testSucceeded = !server.name.isEmpty
        switch server.transportConfig {
        case let .http(serverURL, serverHeaders):
            transport = .httpSSE
            url = serverURL
            headerEntries = serverHeaders.sorted { $0.key < $1.key }
                .map { MCPFormEntry(key: $0.key, value: $0.value) }
            command = ""
            argumentEntries = []
            envEntries = []
        case let .stdio(serverCommand, serverArguments, serverEnvironment):
            transport = .stdio
            url = ""
            headerEntries = []
            command = serverCommand
            argumentEntries = serverArguments.map { MCPFormEntry(key: "", value: $0) }
            envEntries = serverEnvironment.sorted { $0.key < $1.key }
                .map { MCPFormEntry(key: $0.key, value: $0.value) }
        }
    }

    var isValid: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch transport {
        case .stdio: return !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .httpSSE: return !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var canSave: Bool {
        isValid && testSucceeded
    }

    var toolPrefixPlaceholder: String {
        MCPServer.sanitizedToolPrefix(name.isEmpty ? "server" : name)
    }

    func buildServer() -> MCPServer {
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
            id: serverID,
            name: trimName,
            transportConfig: config,
            enabled: enabled,
            toolPrefix: resolvedPrefix
        )
    }

    func resetTest() {
        testResult = nil
        testSucceeded = false
    }

    func normalizedDictionary(from entries: [MCPFormEntry]) -> MCPKeyValueNormalizationResult {
        MCPServer.normalizedKeyValueDictionary(entries.map { MCPKeyValueEntry(key: $0.key, value: $0.value) })
    }

    func validateUniqueKeys() -> Bool {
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

@MainActor
struct MCPEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let onSave: (MCPServer) -> Void
    @State private var form: MCPEditorFormModel

    init(server: MCPServer, onSave: @escaping (MCPServer) -> Void) {
        self.onSave = onSave
        _form = State(initialValue: MCPEditorFormModel(server: server))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                MCPEditorForm(form: form, onTest: startTest)
                    .onChange(of: form.name) { _, _ in form.resetTest() }
                    .onChange(of: form.transport) { _, _ in form.resetTest() }
                    .onChange(of: form.command) { _, _ in form.resetTest() }
                    .onChange(of: form.url) { _, _ in form.resetTest() }
                    .onChange(of: form.argumentEntries) { _, _ in form.resetTest() }
                    .onChange(of: form.envEntries) { _, _ in form.resetTest() }
                    .onChange(of: form.headerEntries) { _, _ in form.resetTest() }
                    .onChange(of: form.toolPrefix) { _, _ in form.resetTest() }
                    .padding(24)
            }
            .navigationTitle(form.isNew ? "Add MCP Server" : "Edit MCP Server")
            .toolbar { toolbarContent }
        }
        .frame(width: 480)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { dismiss() }
                .disabled(form.isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
            if form.isSaving {
                ProgressView().controlSize(.small)
            } else {
                Button(form.isNew ? "Add" : "Save") {
                    Task { await saveWithValidation() }
                }
                .disabled(!form.canSave)
                .accessibilityIdentifier("settings.mcp.save")
            }
        }
    }

    private func startTest() {
        form.isTesting = true
        form.testResult = nil
        Task { await testConnection() }
    }

    private func testConnection() async {
        guard form.validateUniqueKeys() else {
            form.isTesting = false
            return
        }
        let candidate = form.buildServer()
        do {
            let tools = try await appState.mcpService.validateMCPServer(candidate)
            form.testResult = MCPTestResult(
                isSuccess: true,
                message: tools.isEmpty
                    ? "Connected successfully"
                    : "Connected — \(tools.count) tool(s) found"
            )
            form.testSucceeded = true
        } catch {
            form.testResult = MCPTestResult(isSuccess: false, message: error.localizedDescription)
            form.testSucceeded = false
        }
        form.isTesting = false
    }

    private func saveWithValidation() async {
        form.isSaving = true
        form.saveError = nil
        guard form.validateUniqueKeys() else {
            form.isSaving = false
            return
        }
        let updated = form.buildServer()
        do {
            _ = try await appState.mcpService.validateMCPServer(updated)
            onSave(updated)
            dismiss()
        } catch {
            form.saveError = error.localizedDescription
        }
        form.isSaving = false
    }
}
