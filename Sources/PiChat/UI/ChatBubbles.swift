import PiChat
import SwiftUI

struct TypingIndicatorView: View {
    @State private var animating = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0 ..< 3, id: \.self) { index in
                Circle()
                    .fill(.secondary)
                    .frame(width: 6, height: 6)
                    .scaleEffect(animating ? 1.0 : 0.5)
                    .opacity(animating ? 0.8 : 0.3)
                    .animation(
                        .easeInOut(duration: 0.6).repeatForever().delay(Double(index) * 0.15),
                        value: animating
                    )
            }
        }
        .onAppear { animating = true }
        .onDisappear { animating = false }
    }
}

struct ModelPickerView: View {
    let modelName: String
    let providerProfiles: [ProviderProfile]
    let authTokenProvider: (String) -> String?
    let modelPreferences: ModelPreferences
    let currentProviderID: String
    let onModelSelected: (String, String?) -> Void
    let cachedCatalogs: [String: ModelCatalog]
    let onCatalogsUpdated: (([String: ModelCatalog]) -> Void)?
    @State private var customModel: String = ""
    @State private var catalogs: [String: ModelCatalog] = [:]
    @State private var localModels: [String] = []
    @State private var localGroups: [ProviderModelGroup] = []
    @State private var remoteGroups: [ProviderModelGroup] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searchText: String = ""
    @State private var showLocal = true
    @State private var collapsedProviders: Set<String> = []
    @Environment(\.dismiss) private var dismiss

    private var hasDisplayedModels: Bool {
        !localModels.isEmpty || remoteGroups.contains { !$0.models.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading, !hasDisplayedModels {
                    ProgressView("Loading models…")
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else if let errorMessage, !hasDisplayedModels {
                    VStack(spacing: 12) {
                        Text("Error loading models")
                            .font(.subheadline)
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await loadModels() }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    VStack(spacing: 0) {
                        let remoteCount = remoteGroups.flatMap(\.models).count
                        if !localModels.isEmpty || remoteCount > 0 {
                            Picker("Source", selection: $showLocal) {
                                Text("Local (\(localModels.count))").tag(true)
                                Text("Remote (\(remoteCount))").tag(false)
                            }
                            .pickerStyle(.segmented)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .accessibilityIdentifier("chat.modelPicker.sourcePicker")
                        }
                        pickerContent
                    }
                }
            }
            .navigationTitle("Select Model")
            .searchable(text: $searchText, prompt: "Search models...")
            .toolbar {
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
        }
        .task {
            catalogs = cachedCatalogs
            rebuildLists()
            await loadModels()
        }
    }

    // MARK: - Picker content

    private var pickerContent: some View {
        List {
            // Favorites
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

            if showLocal {
                // Local models retain their serving provider so selection is unambiguous.
                let groups = filteredLocalGroups()
                if groups.isEmpty {
                    Section {
                        ContentUnavailableView.search(text: searchText)
                    }
                } else {
                    ForEach(groups, id: \.providerID) { group in
                        let isCollapsed = !searchText.isEmpty ? false : collapsedProviders.contains(group.providerID)
                        Section {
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
                }
            } else {
                // Remote — grouped by provider profile
                let groups = filteredRemoteGroups()
                if groups.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    ForEach(groups, id: \.providerID) { group in
                        let isCollapsed = !searchText.isEmpty ? false : collapsedProviders.contains(group.providerID)
                        Section {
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
                }
            }

            // Custom model entry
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
        .listStyle(.inset)
        .accessibilityIdentifier("chat.modelPicker.list")
    }

    // MARK: - Provider header

    private func providerHeader(
        name: String,
        id: String,
        count: Int,
        isCollapsed: Bool
    ) -> some View {
        Button {
            withAnimation(.spring(response: 0.25)) {
                if isCollapsed {
                    collapsedProviders.remove(id)
                } else {
                    collapsedProviders.insert(id)
                }
            }
        } label: {
            HStack {
                Text(name)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Spacer()
                Text("\(count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.ultraThinMaterial, in: .capsule)
                Image(systemName: "chevron.right")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Row

    private func modelRow(_ model: String, isLocal: Bool, preferredProviderID: String? = nil) -> some View {
        Button {
            let resolvedID = ModelProviderResolver.resolve(
                modelID: model,
                profiles: providerProfiles,
                catalogs: catalogs,
                currentProviderID: currentProviderID,
                preferredProviderID: preferredProviderID
            )
            onModelSelected(model, resolvedID)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isLocal ? "cpu" : "cloud")
                    .font(.caption)
                    .foregroundStyle(isLocal ? .blue : .purple)
                    .frame(width: 28, height: 28)
                    .background {
                        (isLocal ? Color.blue : Color.purple)
                            .opacity(0.1)
                            .clipShape(.circle)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(shortModelName(model))
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    Text(model)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if let ownerName = ownerProfileName(for: model), ownerName != currentProviderName {
                    Text(ownerName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: .capsule)
                        .lineLimit(1)
                }
                if modelPreferences.isFavorite(model) {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                }
                if model == modelName {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                modelPreferences.toggleFavorite(modelID: model)
            } label: {
                Label(
                    modelPreferences.isFavorite(model) ? "Unfavorite" : "Favorite",
                    systemImage: modelPreferences.isFavorite(model) ? "star.slash" : "star.fill"
                )
            }
            .tint(.yellow)
        }
    }

    private var currentProviderName: String? {
        providerProfiles.first(where: { $0.id == currentProviderID })?.name
    }

    private func ownerProfileName(for model: String) -> String? {
        guard
            let ownerID = ModelProviderResolver.owner(
                of: model,
                profiles: providerProfiles,
                catalogs: catalogs
            ) else { return nil }
        return providerProfiles.first(where: { $0.id == ownerID })?.name
    }

    // MARK: - Helpers

    /// Order-preserving filter for local models. Sorts only when searching.
    private func filteredLocalModels(from models: [String]) -> [String] {
        if searchText.isEmpty {
            return models
        }
        return models
            .filter { $0.localizedCaseInsensitiveContains(searchText) }
            .sorted { shortModelName($0).localizedStandardCompare(shortModelName($1)) == .orderedAscending }
    }

    private func filteredLocalGroups() -> [ProviderModelGroup] {
        localGroups.compactMap { group in
            let models = filteredLocalModels(from: group.models)
            return models.isEmpty ? nil : ProviderModelGroup(
                providerName: group.providerName,
                providerID: group.providerID,
                models: models
            )
        }
    }

    private func reorderLocalModels(in group: ProviderModelGroup, from: IndexSet, to: Int) {
        var reordered = group.models
        reordered.move(fromOffsets: from, toOffset: to)

        let groupModelIDs = Set(group.models)
        let existingOrder = modelPreferences.orderedLocalModels(localModels)
        let insertionIndex = existingOrder.firstIndex { groupModelIDs.contains($0) } ?? existingOrder.count
        var preferredOrder = existingOrder.filter { !groupModelIDs.contains($0) }
        preferredOrder.insert(contentsOf: reordered, at: min(insertionIndex, preferredOrder.count))
        modelPreferences.setLocalOrder(preferredOrder)
        rebuildLists()
    }

    /// Always sorts alphabetically — used for remote groups and favorites.
    private func filteredModels(from models: [String]) -> [String] {
        let filtered = searchText.isEmpty ? models : models.filter { $0.localizedCaseInsensitiveContains(searchText) }
        return filtered.sorted { shortModelName($0).localizedStandardCompare(shortModelName($1)) == .orderedAscending }
    }

    private func filteredRemoteGroups() -> [ProviderModelGroup] {
        if searchText.isEmpty {
            return remoteGroups
        }
        return remoteGroups.compactMap { group in
            let filtered = group.models.filter { $0.localizedCaseInsensitiveContains(searchText) }
                .sorted { shortModelName($0).localizedStandardCompare(shortModelName($1)) == .orderedAscending }
            return filtered.isEmpty ? nil : ProviderModelGroup(
                providerName: group.providerName,
                providerID: group.providerID,
                models: filtered
            )
        }
    }

    private func shortModelName(_ id: String) -> String {
        id.components(separatedBy: "/").last ?? id
    }

    private func loadModels() async {
        if catalogs.isEmpty, !cachedCatalogs.isEmpty {
            catalogs = cachedCatalogs
        }
        rebuildLists()

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        var lastError: Error?

        for profile in providerProfiles {
            let token = authTokenProvider(profile.id)
            do {
                let catalog = try await ModelCatalogService().fetchCatalog(
                    for: profile,
                    authToken: token
                )
                catalogs[profile.id] = catalog
                rebuildLists()
                onCatalogsUpdated?(catalogs)
            } catch {
                lastError = error
            }
        }

        if !hasDisplayedModels, let lastError {
            errorMessage = lastError.localizedDescription
        }

        let allRemote = remoteGroups.flatMap(\.models)
        if !modelName.isEmpty, allRemote.contains(modelName), !localModels.contains(modelName) {
            showLocal = false
        }
    }

    private func rebuildLists() {
        let snapshot = ModelCatalogAggregator.aggregate(
            profiles: providerProfiles,
            catalogs: catalogs
        )
        localModels = modelPreferences.orderedLocalModels(snapshot.local)
        localGroups = snapshot.localGroups.map { group in
            ProviderModelGroup(
                providerName: group.providerName,
                providerID: group.providerID,
                models: modelPreferences.orderedLocalModels(group.models)
            )
        }
        remoteGroups = snapshot.remoteGroups
    }
}

struct ThinkingBubble: View {
    let content: String
    var copyText: String = ""
    var collapsible: Bool = true
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if collapsible {
                    Button {
                        withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "brain")
                                .font(.caption)
                            Text("Thinking")
                                .font(.caption)
                                .fontWeight(.medium)
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.caption2.bold())
                                .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        }
                        .foregroundStyle(.secondary)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("chat.thinkingToggle")
                } else {
                    Image(systemName: "brain")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Thinking")
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }

            if !collapsible || isExpanded {
                CopyableBubbleContent(copyText: copyText) {
                    Text(content)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(8)
                .background(.ultraThinMaterial, in: .rect(cornerRadius: 8))
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background {
            Rectangle()
                .fill(Material.regularMaterial.opacity(0.5))
                .clipShape(.rect(cornerRadius: 16))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("chat.thinkingBubble")
    }
}

struct CopyButton: View {
    let text: String
    var tint: Color = .secondary
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                .font(.caption2)
                .foregroundStyle(copied ? .green : tint)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(copied)
    }
}

struct CopyableBubbleContent<Content: View>: View {
    let copyText: String
    private let content: () -> Content
    private let copyButtonTopOffset: CGFloat = -4

    init(copyText: String, @ViewBuilder content: @escaping () -> Content) {
        self.copyText = copyText
        self.content = content
    }

    var body: some View {
        content()
            .padding(.trailing, copyText.isEmpty ? 0 : 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topTrailing) {
                if !copyText.isEmpty {
                    CopyButton(text: copyText)
                        .offset(y: copyButtonTopOffset)
                }
            }
    }
}
