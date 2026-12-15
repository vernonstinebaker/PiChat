import PiChat
import SwiftUI

struct MCPEditorForm: View {
    @Bindable var form: MCPEditorFormModel
    let onTest: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            serverSection
            MCPDivider()
            transportSection
            MCPDivider()
            optionsSection
            MCPDivider()
            connectionTestSection
            if let error = form.saveError {
                SettingsErrorNotice(message: error)
            }
        }
    }

    private var serverSection: some View {
        MCPSubsection(label: "Server") {
            VStack(alignment: .leading, spacing: 12) {
                nameField
                transportField
                enabledToggle
            }
        }
    }

    private var nameField: some View {
        MCPField(label: "Name") {
            TextField(
                "",
                text: $form.name,
                prompt: Text("server-name").foregroundStyle(.tertiary)
            )
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("settings.mcp.name")
        }
    }

    private var transportField: some View {
        MCPField(label: "Transport") {
            Picker("", selection: $form.transport) {
                Text("stdio").tag(MCPServer.Transport.stdio)
                Text("HTTP").tag(MCPServer.Transport.httpSSE)
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var enabledToggle: some View {
        HStack {
            Text("Enabled")
                .font(.system(size: 13, weight: .medium))
            Spacer()
            Toggle("", isOn: $form.enabled)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    @ViewBuilder
    private var transportSection: some View {
        if form.transport == .stdio {
            stdioSection
        } else {
            httpSection
        }
    }

    private var stdioSection: some View {
        MCPSubsection(label: "Stdio") {
            VStack(alignment: .leading, spacing: 12) {
                commandField
                argumentRows
                addArgumentButton
            }
        }
    }

    private var commandField: some View {
        MCPField(label: "Command") {
            TextField(
                "",
                text: $form.command,
                prompt: Text("~/bin/server-name").foregroundStyle(.tertiary)
            )
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            .accessibilityIdentifier("settings.mcp.command")
        }
    }

    private var argumentRows: some View {
        ForEach($form.argumentEntries) { $entry in
            HStack(spacing: 8) {
                TextField(
                    "",
                    text: $entry.value,
                    prompt: Text("argument").foregroundStyle(.tertiary)
                )
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                removeButton {
                    form.argumentEntries.removeAll { $0.id == entry.id }
                }
            }
        }
    }

    private var addArgumentButton: some View {
        Button {
            form.argumentEntries.append(MCPFormEntry(key: "", value: ""))
        } label: {
            Label("Add Argument", systemImage: "plus.circle")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }

    private var httpSection: some View {
        MCPSubsection(label: "HTTP") {
            VStack(alignment: .leading, spacing: 12) {
                urlField
                headerRows
                addHeaderButton
            }
        }
    }

    private var urlField: some View {
        MCPField(label: "URL") {
            TextField(
                "",
                text: $form.url,
                prompt: Text("http://host:8931/mcp").foregroundStyle(.tertiary)
            )
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            .accessibilityIdentifier("settings.mcp.url")
        }
    }

    private var headerRows: some View {
        ForEach($form.headerEntries) { $entry in
            MCPKeyValueRow(
                key: $entry.key,
                value: $entry.value,
                keyPlaceholder: "Header-Name",
                valuePlaceholder: "value",
                separator: ":"
            ) {
                form.headerEntries.removeAll { $0.id == entry.id }
            }
        }
    }

    private var addHeaderButton: some View {
        Button {
            form.headerEntries.append(MCPFormEntry(key: "", value: ""))
        } label: {
            Label("Add Header", systemImage: "plus.circle")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }
}

private extension MCPEditorForm {
    private var optionsSection: some View {
        MCPSubsection(label: "Options") {
            VStack(alignment: .leading, spacing: 12) {
                toolPrefixField
                envRows
                addEnvButton
                optionsHint
            }
        }
    }

    private var toolPrefixField: some View {
        MCPField(label: "Tool Prefix") {
            TextField(
                "",
                text: $form.toolPrefix,
                prompt: Text(form.toolPrefixPlaceholder).foregroundStyle(.tertiary)
            )
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            .accessibilityIdentifier("settings.mcp.toolPrefix")
        }
    }

    private var envRows: some View {
        ForEach($form.envEntries) { $entry in
            MCPKeyValueRow(
                key: $entry.key,
                value: $entry.value,
                keyPlaceholder: "VARIABLE_NAME",
                valuePlaceholder: "value",
                separator: "="
            ) {
                form.envEntries.removeAll { $0.id == entry.id }
            }
        }
    }

    private var addEnvButton: some View {
        Button {
            form.envEntries.append(MCPFormEntry(key: "", value: ""))
        } label: {
            Label("Add Env Variable", systemImage: "plus.circle")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }

    private var optionsHint: some View {
        Text(
            "Tool prefix namespaces tool names. Leave empty to use the server name. " +
                "Env variables are passed to the MCP process."
        )
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private var connectionTestSection: some View {
        MCPSubsection(label: "Connection Test") {
            VStack(alignment: .leading, spacing: 12) {
                testButton
                if let result = form.testResult {
                    MCPTestResultBanner(result: result)
                }
            }
        }
    }

    private var testButton: some View {
        Button(action: onTest) {
            testButtonLabel
        }
        .disabled(!form.isValid || form.isTesting)
        .accessibilityIdentifier("settings.mcp.test")
    }

    @ViewBuilder
    private var testButtonLabel: some View {
        if form.isTesting {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Testing…")
            }
        } else {
            Label("Test Connection", systemImage: "bolt")
        }
    }

    private func removeButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "minus.circle.fill")
                .foregroundStyle(.red)
        }
        .buttonStyle(.plain)
    }
}

private struct MCPTestResultBanner: View {
    let result: MCPTestResult

    var body: some View {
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
