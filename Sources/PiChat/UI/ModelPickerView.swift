import PiChat
import SwiftUI

struct ModelPickerView: View {
    let modelName: String
    let providerProfiles: [ProviderProfile]
    let authTokenProvider: (String) -> String?
    let modelPreferences: ModelPreferences
    let currentProviderID: String
    let onModelSelected: (String, String?) -> Void
    let cachedCatalogs: [String: ModelCatalog]
    let onCatalogsUpdated: (([String: ModelCatalog]) -> Void)?
    @State var customModel: String = ""
    @State var catalogs: [String: ModelCatalog] = [:]
    @State var localModels: [String] = []
    @State var localGroups: [ProviderModelGroup] = []
    @State var remoteGroups: [ProviderModelGroup] = []
    @State var isLoading = false
    @State var errorMessage: String?
    @State var searchText: String = ""
    @State var showLocal = true
    @State var collapsedProviders: Set<String> = []
    @Environment(\.dismiss) private var dismiss

    var hasDisplayedModels: Bool {
        !localModels.isEmpty || remoteGroups.contains { !$0.models.isEmpty }
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Select Model")
                .searchable(text: $searchText, prompt: "Search models...")
                .toolbar { toolbarContent }
        }
        .task {
            catalogs = cachedCatalogs
            rebuildLists()
            await loadModels()
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading, !hasDisplayedModels {
            ProgressView("Loading models…")
                .frame(maxWidth: .infinity, minHeight: 200)
        } else if let errorMessage, !hasDisplayedModels {
            loadErrorView(errorMessage)
        } else {
            pickerBody
        }
    }

    private func loadErrorView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Text("Error loading models")
                .font(.subheadline)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Retry") {
                Task { await loadModels() }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }

    private var pickerBody: some View {
        VStack(spacing: 0) {
            let remoteCount = remoteGroups.flatMap(\.models).count
            if !localModels.isEmpty || remoteCount > 0 {
                sourcePicker(remoteCount: remoteCount)
            }
            pickerContent
        }
    }

    private func sourcePicker(remoteCount: Int) -> some View {
        Picker("Source", selection: $showLocal) {
            Text("Local (\(localModels.count))").tag(true)
            Text("Remote (\(remoteCount))").tag(false)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityIdentifier("chat.modelPicker.sourcePicker")
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { dismiss() }
                .accessibilityIdentifier("chat.modelPicker.cancel")
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                Task { await loadModels() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .disabled(isLoading)
            .accessibilityIdentifier("chat.modelPicker.refresh")
        }
    }

    private var pickerContent: some View {
        List {
            favoritesSection
            if showLocal {
                localSection
            } else {
                remoteSection
            }
            customModelSection
        }
        .listStyle(.inset)
        .accessibilityIdentifier("chat.modelPicker.list")
    }
}

private extension ModelPickerView {
    @ViewBuilder
    var favoritesSection: some View {
        let allModels = localModels + remoteGroups.flatMap(\.models)
        let favModels = allModels.filter { modelPreferences.isFavorite($0) }
        let filteredFavs = filteredModels(from: favModels)
        if searchText.isEmpty, !filteredFavs.isEmpty {
            Section {
                ForEach(filteredFavs, id: \.self) { model in
                    modelRow(
                        model,
                        isLocal: localModels.contains(model),
                        preferredProviderID: ModelProviderResolver.owner(
                            of: model,
                            profiles: providerProfiles,
                            catalogs: catalogs
                        )
                    )
                }
            } header: {
                Label("Favorites", systemImage: "star.fill")
                    .foregroundStyle(.yellow)
            }
        }
    }

    @ViewBuilder
    var localSection: some View {
        let groups = filteredLocalGroups()
        if groups.isEmpty {
            Section {
                ContentUnavailableView.search(text: searchText)
            }
        } else {
            ForEach(groups, id: \.providerID) { group in
                localGroupSection(group)
            }
        }
    }

    func localGroupSection(_ group: ProviderModelGroup) -> some View {
        let isCollapsed = !searchText.isEmpty ? false : collapsedProviders.contains(group.providerID)
        return Section {
            if !isCollapsed {
                ForEach(group.models, id: \.self) { model in
                    modelRow(model, isLocal: true, preferredProviderID: group.providerID)
                }
                .onMove { from, to in
                    guard searchText.isEmpty else { return }
                    reorderLocalModels(in: group, from: from, to: to)
                }
            }
        } header: {
            providerHeader(
                name: group.providerName,
                id: group.providerID,
                count: group.models.count,
                isCollapsed: isCollapsed
            )
        }
    }

    @ViewBuilder
    var remoteSection: some View {
        let groups = filteredRemoteGroups()
        if groups.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            ForEach(groups, id: \.providerID) { group in
                remoteGroupSection(group)
            }
        }
    }

    func remoteGroupSection(_ group: ProviderModelGroup) -> some View {
        let isCollapsed = !searchText.isEmpty ? false : collapsedProviders.contains(group.providerID)
        return Section {
            if !isCollapsed {
                ForEach(group.models, id: \.self) { model in
                    modelRow(model, isLocal: false, preferredProviderID: group.providerID)
                }
            }
        } header: {
            providerHeader(
                name: group.providerName,
                id: group.providerID,
                count: group.models.count,
                isCollapsed: isCollapsed
            )
        }
    }

    var customModelSection: some View {
        Section("Custom") {
            HStack {
                TextField("Enter model id…", text: $customModel)
                    .textFieldStyle(.plain)
                Button("Use") {
                    guard !customModel.isEmpty else { return }
                    onModelSelected(customModel, currentProviderID)
                    dismiss()
                }
                .disabled(customModel.isEmpty)
            }
        }
    }

    func providerHeader(name: String, id: String, count: Int, isCollapsed: Bool) -> some View {
        ModelPickerProviderHeader(name: name, count: count, isCollapsed: isCollapsed) {
            toggleCollapsed(id, isCollapsed: isCollapsed)
        }
    }

    func toggleCollapsed(_ id: String, isCollapsed: Bool) {
        withAnimation(.spring(response: 0.25)) {
            if isCollapsed {
                collapsedProviders.remove(id)
            } else {
                collapsedProviders.insert(id)
            }
        }
    }

    func modelRow(_ model: String, isLocal: Bool, preferredProviderID: String? = nil) -> some View {
        ModelPickerRow(
            model: model,
            isLocal: isLocal,
            preferredProviderID: preferredProviderID,
            modelName: modelName,
            providerProfiles: providerProfiles,
            catalogs: catalogs,
            currentProviderID: currentProviderID,
            modelPreferences: modelPreferences
        ) { resolvedID in
            onModelSelected(model, resolvedID)
            dismiss()
        }
    }
}
