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
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Temperature: \(temperature, specifier: "%.1f")")
                            .font(.caption)
                        Slider(value: $temperature, in: 0 ... 2.0, step: 0.1)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Max Tokens: \(Int(maxTokens))")
                            .font(.caption)
                        Slider(value: $maxTokens, in: 256 ... 32768, step: 256)
                            .onChange(of: maxTokens) { _, new in
                                appState.maxTokens = Int(new)
                                appState.saveSettings()
                            }
                    }
                }

                Section("Sessions") {
                    HStack {
                        Text("\(appState.sessions.count) session\(appState.sessions.count == 1 ? "" : "s")")
                        Spacer()
                        Button("New Session") {
                            appState.newSession()
                        }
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
