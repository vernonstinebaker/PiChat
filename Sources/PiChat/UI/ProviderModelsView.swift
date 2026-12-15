import PiChat
import SwiftUI

struct ProviderModelsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let profile: ProviderProfile
    let authTokenProvider: () -> String?

    @State private var catalog: ModelCatalog?
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var showLocal = false // default remote until catalog loads
    @State private var searchText = ""

    private var localModels: [String] {
        catalog?.local ?? []
    }

    private var remoteModels: [String] {
        catalog?.remote ?? []
    }

    private var filteredLocalModels: [String] {
        guard !searchText.isEmpty else { return localModels }
        return localModels.filter { $0.localizedCaseInsensitiveContains(searchText) }
    }

    private var filteredRemoteModels: [String] {
        guard !searchText.isEmpty else { return remoteModels }
        return remoteModels.filter { $0.localizedCaseInsensitiveContains(searchText) }
    }

    private var hasLocal: Bool {
        !localModels.isEmpty
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(profile.name)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            dismiss()
                        }
                    }
                }
                .frame(width: 480, height: 400)
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if hasLocal {
                sourcePicker
            }
            contentBody
        }
        .task { await loadCatalog() }
        .accessibilityIdentifier("provider.models.view")
        .refreshable {
            await loadCatalog()
        }
        .searchable(text: $searchText, prompt: "Search models…")
    }

    private var sourcePicker: some View {
        Picker("Source", selection: $showLocal) {
            Text("Local (\(localModels.count))").tag(true)
            Text("Remote (\(remoteModels.count))").tag(false)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var contentBody: some View {
        if isLoading {
            loadingView
        } else if let error = loadError {
            errorView(error)
        } else if showLocal, localModels.isEmpty {
            emptyLocalView
        } else if !showLocal, remoteModels.isEmpty {
            emptyRemoteView
        } else {
            modelsList
        }
    }

    private var loadingView: some View {
        VStack {
            Spacer()
            ProgressView("Loading models…").padding()
            Spacer()
        }
    }

    private func errorView(_ error: String) -> some View {
        ContentUnavailableView {
            Label("Failed to Load", systemImage: "exclamationmark.triangle")
        } description: {
            Text(error)
        } actions: {
            Button("Retry") { Task { await loadCatalog() } }
        }
    }

    private var emptyLocalView: some View {
        ContentUnavailableView(
            "No Local Models",
            systemImage: "cpu",
            description: Text("Start MLX or lmstudio-server to serve local models.")
        )
    }

    private var emptyRemoteView: some View {
        ContentUnavailableView(
            "No Remote Models",
            systemImage: "cloud.slash",
            description: Text("This provider did not return any remote models.")
        )
    }

    private var modelsList: some View {
        List(showLocal ? filteredLocalModels : filteredRemoteModels, id: \.self) { modelID in
            ModelIDRow(
                modelID: modelID,
                isCurrent: currentModelID == modelID,
                onSelect: { setCurrentModel(modelID) }
            )
        }
        .listStyle(.plain)
    }

    private var currentModelID: String {
        appState.sessionService.selectedSession?.selectedModel ?? appState.modelName
    }

    private func loadCatalog() async {
        isLoading = true
        loadError = nil
        do {
            let fetchedCatalog = try await ModelCatalogService().fetchCatalog(
                for: profile,
                authToken: authTokenProvider()
            )
            catalog = fetchedCatalog
            appState.cachedModelCatalogs[profile.id] = fetchedCatalog
            // Auto-select local only if local models exist
            if localModels.isEmpty {
                showLocal = false
            }
        } catch {
            loadError = error.localizedDescription
        }
        isLoading = false
    }

    private func setCurrentModel(_ modelID: String) {
        appState.selectModel(modelID, providerID: profile.id)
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
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(modelID, forType: .string)
            }
        }
        .accessibilityIdentifier("provider.models.row.\(modelID)")
    }
}
