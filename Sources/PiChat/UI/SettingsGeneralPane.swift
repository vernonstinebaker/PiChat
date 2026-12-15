import PiChat
import SwiftUI

struct SettingsPathEntry: Identifiable {
    let id: UUID
    var value: String

    init(id: UUID = UUID(), value: String) {
        self.id = id
        self.value = value
    }
}

struct SettingsGeneralPane: View {
    @Binding var requestTimeout: Double
    @Binding var colorScheme: String
    @Binding var compactionEnabled: Bool
    @Binding var compactionThreshold: Double
    @Binding var pathEntries: [SettingsPathEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            requestSettings
            contextSettings
            appearanceSettings
            SettingsEnvironmentPathEditor(pathEntries: $pathEntries)
        }
    }

    private var requestSettings: some View {
        SettingsSurface(title: "Requests", subtitle: "Behavior applied to all provider calls.") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Request Timeout")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(requestTimeout))s")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Slider(value: $requestTimeout, in: 10 ... 600, step: 10)
            }
        }
    }

    private var contextSettings: some View {
        SettingsSurface(title: "Context", subtitle: "Automatic compaction of long conversations.") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Compact long conversations", isOn: $compactionEnabled)

                if compactionEnabled {
                    compactionControls
                }
            }
        }
    }

    private var compactionControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Compaction Threshold")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(Int((compactionThreshold * 100).rounded()))%")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Slider(value: $compactionThreshold, in: 0.5 ... 0.95, step: 0.05)

            Text(
                "When a conversation approaches this fraction of the model's "
                    + "context window, older messages are summarized automatically."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var appearanceSettings: some View {
        SettingsSurface(title: "Appearance", subtitle: "How PiChat looks on this device.") {
            Picker("Color Scheme", selection: $colorScheme) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.segmented)
            .onChange(of: colorScheme) { _, newValue in
                UserDefaults.standard.set(newValue, forKey: "colorScheme")
                applyColorScheme(newValue)
            }
        }
    }
}

struct SettingsEnvironmentPathEditor: View {
    @Binding var pathEntries: [SettingsPathEntry]

    var body: some View {
        SettingsSurface(
            title: "Environment",
            subtitle: "Additional directories prepended to PATH for shell commands."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                pathRows
                addButton
                if !pathEntries.isEmpty {
                    clearButton
                }
            }
        }
    }

    private var pathRows: some View {
        ForEach($pathEntries) { $entry in
            HStack(spacing: 8) {
                TextField(
                    "",
                    text: $entry.value,
                    prompt: Text("/opt/homebrew/bin").foregroundStyle(.tertiary)
                )
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                removeButton(for: entry.id)
            }
        }
    }

    private func removeButton(for id: UUID) -> some View {
        Button {
            pathEntries.removeAll { $0.id == id }
        } label: {
            Image(systemName: "minus.circle.fill")
                .foregroundStyle(.red)
        }
        .buttonStyle(.plain)
    }

    private var addButton: some View {
        Button {
            pathEntries.append(SettingsPathEntry(value: ""))
        } label: {
            Label("Add PATH Directory", systemImage: "plus.circle")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }

    private var clearButton: some View {
        Button {
            pathEntries.removeAll()
        } label: {
            Label("Clear All", systemImage: "xmark.circle")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }
}
