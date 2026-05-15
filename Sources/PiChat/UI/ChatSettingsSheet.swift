import PIChat
import SwiftUI

@MainActor
struct ChatSettingsSheet: View {
    @Bindable var viewModel: AgentViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("System Prompt") {
                    TextField("System prompt…", text: $viewModel.systemPrompt, axis: .vertical)
                        .lineLimit(3 ... 6)
                }

                Section("Parameters") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Temperature")
                            Spacer()
                            Text(String(format: "%.1f", viewModel.temperature))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $viewModel.temperature, in: 0 ... 2, step: 0.1)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Max Tokens")
                            Spacer()
                            Text("\(viewModel.maxTokens)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Stepper(
                            value: Binding(
                                get: { viewModel.maxTokens },
                                set: { viewModel.maxTokens = $0 }
                            ),
                            in: 512 ... 32768,
                            step: 512
                        ) {}
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Chat Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .frame(minWidth: 400, minHeight: 350)
        }
    }
}
