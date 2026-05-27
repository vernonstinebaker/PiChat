import PIChat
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
    @Binding var modelName: String
    let preferredModelID: (ModelCatalog, String) -> String?
    let providerProfiles: [ProviderProfile]
    let authTokenProvider: (String) -> String?
    let modelPreferences: ModelPreferences
    @State private var customModel: String = ""
    @State private var localModels: [String] = []
    @State private var remoteModels: [String] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searchText: String = ""
    @State private var showLocal = true
    @State private var collapsedProviders: Set<String> = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("Loading models…")
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else if let errorMessage {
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
                        if !localModels.isEmpty || !remoteModels.isEmpty {
                            Picker("Source", selection: $showLocal) {
                                Text("Local (\(localModels.count))").tag(true)
                                Text("Remote (\(remoteModels.count))").tag(false)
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
            await loadModels()
        }
    }

    // MARK: - Picker content

    private var pickerContent: some View {
        List {
            // Favorites
            let allModels = localModels + remoteModels
            let favModels = allModels.filter { modelPreferences.isFavorite($0) }
            let filteredFavs = filteredModels(from: favModels)
            if searchText.isEmpty, !filteredFavs.isEmpty {
                Section {
                    ForEach(filteredFavs, id: \.self) { model in
                        modelRow(model, isLocal: localModels.contains(model))
                    }
                } header: {
                    Label("Favorites", systemImage: "star.fill")
                        .foregroundStyle(.yellow)
                }
            }

            if showLocal {
                // Local — flat list, user-ordered when not searching
                let filtered = filteredLocalModels(from: localModels)
                Section {
                    if filtered.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                    } else {
                        ForEach(filtered, id: \.self) { model in
                            modelRow(model, isLocal: true)
                        }
                        .onMove { from, to in
                            guard searchText.isEmpty else { return }
                            var reordered = localModels
                            reordered.move(fromOffsets: from, toOffset: to)
                            localModels = reordered
                            modelPreferences.setLocalOrder(reordered)
                        }
                    }
                } header: {
                    Text("Local (\(filtered.count))")
                }
            } else {
                // Remote — grouped by provider
                let filtered = filteredModels(from: remoteModels)
                if filtered.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    let groups = groupedModels(filtered)
                    ForEach(groups, id: \.provider) { group in
                        let isCollapsed = !searchText.isEmpty ? false : collapsedProviders.contains(group.provider)
                        Section {
                            if !isCollapsed {
                                ForEach(group.models, id: \.self) { model in
                                    modelRow(model, isLocal: false)
                                }
                            }
                        } header: {
                            providerHeader(group.provider, count: group.models.count, isCollapsed: isCollapsed)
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
                        modelName = customModel
                        dismiss()
                    }
                    .disabled(customModel.isEmpty)
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .accessibilityIdentifier("chat.modelPicker.list")
    }

    // MARK: - Provider header

    private func providerHeader(_ provider: String, count: Int, isCollapsed: Bool) -> some View {
        Button {
            withAnimation(.spring(response: 0.25)) {
                if isCollapsed {
                    collapsedProviders.remove(provider)
                } else {
                    collapsedProviders.insert(provider)
                }
            }
        } label: {
            HStack {
                Text(provider)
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

    private func modelRow(_ model: String, isLocal: Bool) -> some View {
        Button {
            modelName = model
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isLocal ? "cpu" : "cloud")
                    .font(.caption)
                    .foregroundStyle(isLocal ? .blue : .purple)
                    .frame(width: 28, height: 28)
                    .background((isLocal ? Color.blue : Color.purple).opacity(0.1), in: .circle)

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

    // MARK: - Helpers

    private struct ProviderGroup {
        let provider: String
        let models: [String]
    }

    private func groupedModels(_ models: [String]) -> [ProviderGroup] {
        var groups: [String: [String]] = [:]
        for model in models {
            let provider = model.components(separatedBy: "/").first ?? "Other"
            groups[provider, default: []].append(model)
        }
        return groups.keys.sorted().map { ProviderGroup(provider: $0, models: groups[$0]!) }
    }

    /// Order-preserving filter for local models. Sorts only when searching.
    private func filteredLocalModels(from models: [String]) -> [String] {
        if searchText.isEmpty { return models }
        return models
            .filter { $0.localizedCaseInsensitiveContains(searchText) }
            .sorted { shortModelName($0).localizedStandardCompare(shortModelName($1)) == .orderedAscending }
    }

    /// Always sorts alphabetically — used for remote groups and favorites.
    private func filteredModels(from models: [String]) -> [String] {
        let filtered = searchText.isEmpty ? models : models.filter { $0.localizedCaseInsensitiveContains(searchText) }
        return filtered.sorted { shortModelName($0).localizedStandardCompare(shortModelName($1)) == .orderedAscending }
    }

    private func shortModelName(_ id: String) -> String {
        id.components(separatedBy: "/").last ?? id
    }

    private func loadModels() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        var allLocal: [String] = []
        var allRemote: [String] = []
        var lastError: Error?

        for profile in providerProfiles {
            let token = authTokenProvider(profile.id)
            do {
                let catalog = try await ModelCatalogService().fetchCatalog(
                    for: profile,
                    authToken: token
                )
                allLocal.append(contentsOf: catalog.local)
                for model in catalog.remote {
                    allRemote.append("\(profile.name)/\(model)")
                }
            } catch {
                lastError = error
            }
        }

        localModels = modelPreferences.orderedLocalModels(allLocal)
        remoteModels = allRemote

        autoSelectModel(local: localModels, remote: remoteModels)

        if localModels.isEmpty, remoteModels.isEmpty, let lastError {
            errorMessage = lastError.localizedDescription
        }

        if !modelName.isEmpty, remoteModels.contains(modelName), !localModels.contains(modelName) {
            showLocal = false
        }
    }

    private func autoSelectModel(local: [String], remote: [String]) {
        let catalog = ModelCatalog(local: local, remote: remote)
        guard let preferred = preferredModelID(catalog, modelName) else { return }
        modelName = preferred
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

                if !copyText.isEmpty {
                    CopyButton(text: copyText)
                }
            }

            if !collapsible || isExpanded {
                Text(content)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 8))
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial.opacity(0.5), in: .rect(cornerRadius: 16))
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
