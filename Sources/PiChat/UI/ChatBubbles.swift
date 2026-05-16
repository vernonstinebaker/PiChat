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
    let serverURL: String
    let modelPreferences: ModelPreferences
    @State private var customModel: String = ""
    @State private var localModels: [String] = []
    @State private var remoteModels: [String] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searchText: String = ""
    @State private var showLocal = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text("Select Model")
                        .font(.headline)
                        .accessibilityIdentifier("chat.modelPicker.title")
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.top, 12)
                .padding(.bottom, 8)

                if !localModels.isEmpty || !remoteModels.isEmpty {
                    Picker("Source", selection: $showLocal) {
                        Text("Local (\(localModels.count))").tag(true)
                        Text("Remote (\(remoteModels.count))").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .padding()
                }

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
                        List {
                            let models = currentModels
                            let filtered = filteredModels(from: models)

                            if filtered.isEmpty {
                                ContentUnavailableView.search(text: searchText)
                            } else {
                                let favorites = filtered.filter { modelPreferences.isFavorite($0) }
                                let others = filtered.filter { !modelPreferences.isFavorite($0) }

                                if searchText.isEmpty, !favorites.isEmpty {
                                    Section("Favorites") {
                                        ForEach(favorites, id: \.self) { model in
                                            modelRow(model, isLocal: showLocal)
                                                .contextMenu { favoriteMenu(model) }
                                        }
                                    }
                                }

                                Section(searchText.isEmpty ? (showLocal ? "Local" : "Remote") : "Matches") {
                                    ForEach(others, id: \.self) { model in
                                        modelRow(model, isLocal: showLocal)
                                            .contextMenu { favoriteMenu(model) }
                                    }
                                }
                            }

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
                        .listStyle(.inset)
                        .accessibilityIdentifier("chat.modelPicker.list")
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

    private var currentModels: [String] {
        modelPreferences.sorted(showLocal ? localModels : remoteModels)
    }

    private func filteredModels(from models: [String]) -> [String] {
        guard !searchText.isEmpty else { return models }
        return models.filter {
            $0.localizedCaseInsensitiveContains(searchText)
        }
    }

    private func favoriteMenu(_ model: String) -> some View {
        Button {
            modelPreferences.toggleFavorite(modelID: model)
        } label: {
            Label(
                modelPreferences.isFavorite(model) ? "Remove Favorite" : "Add Favorite",
                systemImage: modelPreferences.isFavorite(model) ? "star.slash" : "star"
            )
        }
    }

    private func modelRow(_ model: String, isLocal: Bool) -> some View {
        Button {
            modelName = model
            dismiss()
        } label: {
            HStack {
                if isLocal {
                    Image(systemName: "desktopcomputer")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
    }

    private func shortModelName(_ id: String) -> String {
        id.components(separatedBy: "/").last ?? id
    }

    private func loadModels() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            async let localFetch = fetchModels(path: "/models/local")
            async let remoteFetch = fetchModels(path: "/models/remote")

            localModels = try await localFetch
            remoteModels = try await remoteFetch

            autoSelectModel(local: localModels, remote: remoteModels)

            if !modelName.isEmpty, remoteModels.contains(modelName), !localModels.contains(modelName) {
                showLocal = false
            }
        } catch {
            let combined = try? await fetchModels(path: "/v1/models")
            if let combined, !combined.isEmpty {
                localModels = combined
                remoteModels = []
                autoSelectModel(local: combined, remote: [])
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Select the best available model.
    /// - If `modelName` is already in the fetched list, keep it.
    /// - If `modelName` is empty or stale (not in list), pick the first favorite, then first local, then first remote.
    private func autoSelectModel(local: [String], remote: [String]) {
        let all = local + remote
        guard !all.isEmpty else { return }
        if !modelName.isEmpty, all.contains(modelName) { return }
        if let fav = all.first(where: { modelPreferences.isFavorite($0) }) {
            modelName = fav
        } else if let first = local.first ?? remote.first {
            modelName = first
        }
    }

    private func fetchModels(path: String) async throws -> [String] {
        guard let url = URL(string: "\(serverURL)\(path)") else {
            throw URLError(.badURL)
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200 ... 299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        struct ModelResponse: Decodable {
            var data: [ModelItem]?
            var models: [ModelItem]?
        }
        struct ModelItem: Decodable {
            var id: String
        }
        let decoded = try JSONDecoder().decode(ModelResponse.self, from: data)
        return (decoded.data ?? decoded.models ?? []).map(\.id)
    }
}

struct LiveThinkingBubble: View {
    let content: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "brain")
                    .font(.caption)
                Text("Thinking")
                    .font(.caption)
                    .fontWeight(.medium)
                Spacer()
            }
            .foregroundStyle(.secondary)

            if content.isEmpty {
                HStack(spacing: 8) {
                    TypingIndicatorView()
                    Text("Waiting for the model...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: .rect(cornerRadius: 8))
            } else {
                Text(content)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 8))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial.opacity(0.5), in: .rect(cornerRadius: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("chat.thinkingBubble")
    }
}

struct StreamingBubble: View {
    let content: String

    var body: some View {
        Text(content)
            .font(.subheadline)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
            .foregroundStyle(.primary)
    }
}

struct LiveStructuredBubble: View {
    let reasoning: String
    let content: String
    var isThinkingModel: Bool = false

    /// Show thinking bubble when:
    /// (a) we have reasoning content, OR
    /// (b) nothing received yet (waiting state), OR
    /// (c) thinking model + content-only state (pre-inversion: backend sends thinking via content first)
    private var showThinkingBubble: Bool {
        !reasoning.isEmpty || content.isEmpty || (isThinkingModel && reasoning.isEmpty && !content.isEmpty)
    }

    /// In pre-inversion state the thinking text lives in `content`; otherwise use `reasoning`.
    private var thinkingBubbleContent: String {
        isThinkingModel && reasoning.isEmpty && !content.isEmpty ? content : reasoning
    }

    /// Show the response bubble only once actual response text is separate from thinking text.
    private var showResponseBubble: Bool {
        !content.isEmpty && (!isThinkingModel || !reasoning.isEmpty)
    }

    /// Thinking text is present AND response has started streaming — collapse to compact row.
    private var responseHasStarted: Bool {
        !reasoning.isEmpty && !content.isEmpty
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                if showThinkingBubble {
                    if responseHasStarted {
                        ThinkingBubble(
                            content: thinkingBubbleContent,
                            copyText: thinkingBubbleContent,
                            collapsible: true
                        )
                        .transition(.opacity)
                    } else {
                        LiveThinkingBubble(content: thinkingBubbleContent)
                            .transition(.opacity)
                    }
                }

                if showResponseBubble {
                    StreamingBubble(content: content)
                }
            }
            .animation(.easeOut(duration: 0.2), value: responseHasStarted)

            Spacer(minLength: 40)
        }
    }
}

struct ToolCallChip: View {
    let call: ToolCall
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.accentColor.opacity(0.6))
                        .frame(width: 6, height: 6)
                    Text(call.name)
                        .font(.caption.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                }
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(formatArgs(call.argumentsJSON))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 6))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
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

private func argsSummary(_ json: String) -> String {
    guard
        let data = json.data(using: .utf8),
        let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
    return dict.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
}

private func formatArgs(_ json: String) -> String {
    guard
        let data = json.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: data),
        let pretty = try? JSONSerialization.data(
            withJSONObject: obj, options: .prettyPrinted
        ),
        let str = String(data: pretty, encoding: .utf8) else { return json }
    return str
}
