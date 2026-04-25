import PIChat
import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var serverURL: String = ""
    @State private var modelName: String = ""
    @State private var temperature: Double = 0.7
    @State private var maxTokensText: String = ""

    var body: some View {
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

                HStack {
                    Text("Max Tokens")
                    TextField("8192", text: $maxTokensText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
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
        .onAppear {
            serverURL = appState.providerBaseURL
            modelName = appState.modelName
            temperature = appState.temperature
            maxTokensText = String(appState.maxTokens)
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
        .onChange(of: maxTokensText) { _, new in
            if let value = Int(new) {
                appState.maxTokens = value
                appState.saveSettings()
            }
        }
        .frame(minWidth: 300, idealWidth: 360)
    }
}
