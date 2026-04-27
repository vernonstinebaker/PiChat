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
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Select Model")
                    .font(.headline)
                Spacer()
                Button {
                    Task { await loadModels() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
                .disabled(isLoading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Divider()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
                TextField("Search models…", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.secondary.opacity(0.06))
            Divider()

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
                    let sortedLocal = modelPreferences.sorted(localModels)
                    let sortedRemote = modelPreferences.sorted(remoteModels)
                    let localFavorites = sortedLocal.filter { modelPreferences.isFavorite($0) }
                    let remoteFavorites = sortedRemote.filter { modelPreferences.isFavorite($0) }

                    List(selection: $modelName) {
                        if searchText.isEmpty {
                            if !localFavorites.isEmpty || !remoteFavorites.isEmpty {
                                Section("Favorites") {
                                    ForEach(localFavorites, id: \.self) { model in
                                        favoriteRow(model)
                                    }
                                    ForEach(remoteFavorites, id: \.self) { model in
                                        favoriteRow(model)
                                    }
                                }
                            }

                            if !sortedLocal.isEmpty {
                                Section("Local") {
                                    ForEach(sortedLocal, id: \.self) { model in
                                        modelRow(model, isLocal: true)
                                            .contextMenu { favoriteMenu(model) }
                                    }
                                }
                            }

                            if !sortedRemote.isEmpty {
                                Section("Remote") {
                                    ForEach(sortedRemote, id: \.self) { model in
                                        modelRow(model, isLocal: false)
                                            .contextMenu { favoriteMenu(model) }
                                    }
                                }
                            }
                        } else {
                            let filtered = (sortedLocal + sortedRemote).filter {
                                $0.localizedCaseInsensitiveContains(searchText)
                            }
                            if !filtered.isEmpty {
                                Section("Matches") {
                                    ForEach(filtered, id: \.self) { model in
                                        modelRow(model, isLocal: false)
                                            .contextMenu { favoriteMenu(model) }
                                    }
                                }
                            }
                        }

                        Section("Custom") {
                            HStack {
                                TextField("Enter model id…", text: $customModel)
                                    .textFieldStyle(.plain)
                                Button("Use") {
                                    if !customModel.isEmpty {
                                        modelName = customModel
                                        dismiss()
                                    }
                                }
                                .disabled(customModel.isEmpty)
                            }
                        }
                    }
                    .listStyle(.inset)
                }
            }
        }
        .task {
            await loadModels()
        }
    }

    private func favoriteRow(_ model: String) -> some View {
        modelRow(model, isLocal: false)
            .contextMenu {
                Button {
                    modelPreferences.toggleFavorite(modelID: model)
                } label: {
                    Label("Remove Favorite", systemImage: "star.slash")
                }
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
        HStack {
            if isLocal {
                Image(systemName: "desktopcomputer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(shortModelName(model))
                    .font(.subheadline)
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

            if modelName.isEmpty, !localModels.isEmpty {
                modelName = localModels[0]
            }
        } catch {
            let combined = try? await fetchModels(path: "/v1/models")
            if let combined, !combined.isEmpty {
                localModels = combined
                remoteModels = []
                if modelName.isEmpty, let first = combined.first {
                    modelName = first
                }
            } else {
                errorMessage = error.localizedDescription
            }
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

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 8) {
                if !reasoning.isEmpty {
                    LiveThinkingBubble(content: reasoning)
                }
                if !content.isEmpty {
                    Text(content)
                        .font(.subheadline)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: .rect(cornerRadius: 16))
                        .foregroundStyle(.primary)
                }
            }
            Spacer(minLength: 40)
        }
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

            Text(content)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: .rect(cornerRadius: 8))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial.opacity(0.5), in: .rect(cornerRadius: 16))
    }
}

struct LiveToolCallBubble: View {
    let toolCalls: [ToolCall]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "hammer")
                    .font(.caption)
                Text("Calling tool\(toolCalls.count > 1 ? "s" : "")")
                    .font(.caption)
                    .fontWeight(.medium)
                Spacer()
                ProgressView()
                    .scaleEffect(0.7)
            }
            .foregroundStyle(.secondary)

            ForEach(toolCalls, id: \.id) { call in
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.accentColor.opacity(0.6))
                        .frame(width: 6, height: 6)
                    Text(call.name)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(argsSummary(call.argumentsJSON))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: .rect(cornerRadius: 6))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial.opacity(0.5), in: .rect(cornerRadius: 16))
    }
}

struct ToolExecutionBubble: View {
    let toolName: String
    let result: String
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                Text(toolName)
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                Text("completed")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                if !result.isEmpty {
                    Image(systemName: "chevron.down")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                }
            }
            .contentShape(.rect)
            .onTapGesture {
                if !result.isEmpty {
                    withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
                }
            }

            if isExpanded, !result.isEmpty {
                Text(truncated(result, maxLines: 12))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 6))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial.opacity(0.5), in: .rect(cornerRadius: 16))
    }

    private func truncated(_ text: String, maxLines: Int) -> String {
        let lines = text.components(separatedBy: "\n")
        if lines.count > maxLines {
            return lines.prefix(maxLines).joined(separator: "\n") + "\n…\(lines.count - maxLines) more lines"
        }
        return text
    }
}

struct FinalMessageBubble: View {
    let message: ChatMessage

    private var assistantDisplay: (reasoning: String?, response: String) {
        if let reasoning = message.reasoningContent {
            let cleaned = ToolCallParser.stripToolCalls(from: reasoning)
            return (cleaned.isEmpty ? nil : cleaned, ToolCallParser.stripToolCalls(from: message.content))
        }
        let raw = message.content
        let cleaned = ToolCallParser.stripToolCalls(from: raw)
        let extracted = ThinkingContentExtractor.extract(from: cleaned)
        if extracted.hasThinking, !extracted.thinking.isEmpty {
            return (
                ToolCallParser.stripToolCalls(from: extracted.thinking),
                ToolCallParser.stripToolCalls(from: extracted.mainContent)
            )
        }
        return (nil, cleaned)
    }

    var body: some View {
        HStack(alignment: .top) {
            if message.role == "user" {
                Spacer(minLength: 60)
            }

            VStack(alignment: message.role == "user" ? .trailing : .leading, spacing: 6) {
                if message.role == "assistant" {
                    let display = assistantDisplay

                    if let reasoningText = display.reasoning {
                        ThinkingBubble(
                            content: reasoningText,
                            copyText: reasoningText,
                            collapsible: !display.response.isEmpty
                        )
                    }

                    if !display.response.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            CodeBlockView(content: display.response)
                            CopyButton(text: display.response)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: .rect(cornerRadius: 16))
                        .foregroundStyle(.primary)
                    }

                    if let toolCalls = message.toolCalls, !toolCalls.isEmpty {
                        ForEach(toolCalls, id: \.id) { call in
                            ToolCallChip(call: call)
                        }
                    }
                } else {
                    Text(message.content)
                        .font(.subheadline)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.accentColor, in: .rect(cornerRadius: 16))
                        .foregroundStyle(.white)
                }
            }

            if message.role != "user" {
                Spacer(minLength: 60)
            }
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

struct ToolResultBubble: View {
    let toolName: String?
    let content: String
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.merge")
                        .font(.caption)
                    Text(toolName ?? "tool")
                        .font(.caption.weight(.medium))
                    Text("result")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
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
                Text(truncated(content, maxLines: 20))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 6))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial.opacity(0.5), in: .rect(cornerRadius: 16))
    }

    private func truncated(_ text: String, maxLines: Int) -> String {
        let lines = text.components(separatedBy: "\n")
        if lines.count > maxLines {
            return lines.prefix(maxLines).joined(separator: "\n") + "\n…\(lines.count - maxLines) more lines"
        }
        return text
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
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial.opacity(0.5), in: .rect(cornerRadius: 16))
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
