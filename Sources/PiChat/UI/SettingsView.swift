import PIChat
import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var serverURL: String = ""
    @State private var modelName: String = ""
    @State private var temperature: Double = 0.7
    @State private var maxTokens: Double = 8192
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
                    TextField("Model Name", text: $modelName)
                        .textFieldStyle(.roundedBorder)
                }

                Section("Generation") {
                    HStack(spacing: 12) {
                        Text("Temperature")
                            .frame(width: 100, alignment: .leading)
                        Slider(value: $temperature, in: 0 ... 2.0, step: 0.1)
                        Text(String(format: "%.1f", temperature))
                            .font(.body.bold().monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }

                    HStack(spacing: 12) {
                        Text("Max Tokens")
                            .frame(width: 100, alignment: .leading)
                        Slider(value: $maxTokens, in: 256 ... 32768, step: 256)
                            .onChange(of: maxTokens) { _, new in
                                appState.maxTokens = Int(new)
                                appState.saveSettings()
                            }
                        Text("\(Int(maxTokens))")
                            .font(.body.bold().monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .onAppear {
            serverURL = appState.providerBaseURL
            modelName = appState.modelName
            temperature = appState.temperature
            maxTokens = Double(appState.maxTokens)
        }
        .onChange(of: serverURL) { _, new in
            appState.providerBaseURL = new
            appState.saveSettings()
        }
        .onChange(of: modelName) { _, new in
            appState.modelName = new
            appState.saveSettings()
        }
        .onChange(of: temperature) { _, new in
            appState.temperature = new
            appState.saveSettings()
        }
    }
}
