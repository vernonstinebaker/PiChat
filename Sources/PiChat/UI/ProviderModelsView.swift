import PIChat
import SwiftUI

struct ProviderModelsView: View {
    @Environment(AppState.self) private var appState
    let profile: ProviderProfile
    let authToken: String?

    @State private var catalog: ModelCatalog?
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var showLocal = true

    private var localModels: [String] {
        catalog?.local ?? []
    }

    private var remoteModels: [String] {
        catalog?.remote ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Source", selection: $showLocal) {
                Text("Local (\(localModels.count))").tag(true)
                Text("Remote (\(remoteModels.count))").tag(false)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if isLoading {
                Spacer()
                ProgressView("Loading models…").padding()
                Spacer()
            } else if let error = loadError {
                ContentUnavailableView {
                    Label("Failed to Load", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Retry") { Task { await loadCatalog() } }
                }
            } else if showLocal, localModels.isEmpty {
                ContentUnavailableView(
                    "No Local Models",
                    systemImage: "cpu",
                    description: Text("Start MLX or lmstudio-server to serve local models.")
                )
            } else if !showLocal, remoteModels.isEmpty {
                ContentUnavailableView(
                    "No Remote Models",
                    systemImage: "cloud.slash",
                    description: Text("This provider did not return any remote models.")
                )
            } else {
                List(showLocal ? localModels : remoteModels, id: \.self) { modelID in
                    ModelIDRow(
                        modelID: modelID,
                        isCurrent: currentModelID == modelID,
                        onSelect: { setCurrentModel(modelID) }
                    )
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(profile.name)
        .task { await loadCatalog() }
        .accessibilityIdentifier("provider.models.view")
    }

    private var currentModelID: String {
        appState.selectedSession?.selectedModel ?? appState.modelName
    }

    private func loadCatalog() async {
        isLoading = true
        loadError = nil
        do {
            catalog = try await ModelCatalogService().fetchCatalog(for: profile, authToken: authToken)
        } catch {
            loadError = error.localizedDescription
        }
        isLoading = false
    }

    private func setCurrentModel(_ modelID: String) {
        if let session = appState.selectedSession {
            session.selectedModel = modelID
            // Invalidate cached view model so it's rebuilt with the new model on next use
            appState.agentViewModels.removeValue(forKey: session.id)
        }
        appState.modelName = modelID
        UserDefaults.standard.set(modelID, forKey: "lastSelectedModel")
    }
}

// MARK: - Model ID Row

private struct ModelIDRow: View {
    let modelID: String
    let isCurrent: Bool
    let onSelect: () -> Void

    private var displayName: String {
        modelID.split(separator: "/").last.map(String.init) ?? modelID
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName)
                    .font(.subheadline)
                    .fontWeight(isCurrent ? .semibold : .regular)
                if displayName != modelID {
                    Text(modelID)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
            }

            Spacer()

            if isCurrent {
                Image(systemName: "checkmark")
                    .font(.caption.bold())
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
        .onTapGesture { onSelect() }
        .contextMenu {
            Button("Use This Model") { onSelect() }
            Divider()
            Button("Copy ID") {
                #if os(macOS)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(modelID, forType: .string)
                #else
                    UIPasteboard.general.string = modelID
                #endif
            }
        }
        .accessibilityIdentifier("provider.models.row.\(modelID)")
    }
}
