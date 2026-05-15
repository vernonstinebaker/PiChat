import AppKit
import PIChat
import SwiftUI

// MARK: - Inspector Pane

enum InspectorPane: String, CaseIterable, Identifiable {
    case settings, parameters, trace

    var id: Self { self }

    var title: String {
        switch self {
        case .settings: "Settings"
        case .parameters: "Parameters"
        case .trace: "Trace"
        }
    }
}

// MARK: - Chat Inspector

@MainActor
struct ChatSettingsSheet: View {
    @Environment(AppState.self) private var appState
    @Bindable var viewModel: AgentViewModel
    @Binding var selectedPane: InspectorPane

    // Settings pane local state
    @State private var serverURL = ""
    @State private var requestTimeout = 60.0
    @State private var colorScheme = "system"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Configuration")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .center)

                HStack {
                    Spacer()
                    Picker("Pane", selection: $selectedPane) {
                        ForEach(InspectorPane.allCases) { pane in
                            Text(pane.title).tag(pane)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                    Spacer()
                }

                switch selectedPane {
                case .settings: settingsPane
                case .parameters: parametersPane
                case .trace: tracePane
                }
            }
            .padding(16)
        }
        .background(.bar)
        .inspectorColumnWidth(min: 260, ideal: 300, max: 360)
        .onAppear { loadSettings() }
        .onDisappear { applySettings() }
    }

    // MARK: - Settings Pane

    @ViewBuilder
    private var settingsPane: some View {
        InspectorCard(title: "Network", subtitle: "OpenAI-compatible inference server.") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Server URL")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("http://127.0.0.1:5801", text: $serverURL)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Request Timeout")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(requestTimeout))s")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $requestTimeout, in: 10 ... 600, step: 10)
                }
            }
        }

        InspectorCard(title: "Appearance", subtitle: "App color scheme.") {
            Picker("Color Scheme", selection: $colorScheme) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .onChange(of: colorScheme) { _, new in
                UserDefaults.standard.set(new, forKey: "colorScheme")
                applyColorScheme(new)
            }
        }
    }

    // MARK: - Parameters Pane

    @ViewBuilder
    private var parametersPane: some View {
        InspectorCard(title: "System Prompt", subtitle: "Instructions pinned to this chat.") {
            TextField("Optional system prompt…", text: $viewModel.systemPrompt, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(4 ... 10)
                .padding(10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        InspectorCard(title: "Sampling", subtitle: "Tune creativity and response budget.") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Response creativity")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.1f", viewModel.temperature))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $viewModel.temperature, in: 0 ... 2, step: 0.1)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Response budget")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(viewModel.maxTokens)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(
                        value: Binding(
                            get: { Double(viewModel.maxTokens) },
                            set: { viewModel.maxTokens = Int($0.rounded()) }
                        ),
                        in: 512 ... 32768,
                        step: 512
                    )
                }
            }
        }
    }

    // MARK: - Trace Pane

    @ViewBuilder
    private var tracePane: some View {
        let entries = buildTraceEntries()

        if entries.isEmpty, !viewModel.isStreaming {
            ContentUnavailableView(
                "No Trace Yet",
                systemImage: "list.bullet.rectangle",
                description: Text("Tool calls and agent steps appear here during a conversation.")
            )
            .padding(.top, 24)
        } else {
            InspectorCard(title: "Agent Trace", subtitle: traceSubtitle(entries: entries)) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { idx, entry in
                        TraceEntryRow(entry: entry)
                        if idx < entries.count - 1 {
                            Divider().padding(.vertical, 4)
                        }
                    }

                    if let toolName = viewModel.currentToolName {
                        Divider().padding(.vertical, 4)
                        HStack(spacing: 6) {
                            Image(systemName: "hammer").font(.caption)
                            Text(toolName).font(.caption.weight(.medium))
                            ProgressView().scaleEffect(0.65)
                            Spacer()
                        }
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                    } else if viewModel.isStreaming, !entries.isEmpty {
                        Divider().padding(.vertical, 4)
                        HStack(spacing: 8) {
                            ProgressView().scaleEffect(0.7)
                            Text("Generating…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func loadSettings() {
        serverURL = appState.providerBaseURL
        requestTimeout = appState.requestTimeout
        colorScheme = UserDefaults.standard.string(forKey: "colorScheme") ?? "system"
    }

    private func applySettings() {
        appState.providerBaseURL = serverURL
        appState.requestTimeout = requestTimeout
        appState.saveSettings()
    }

    private func buildTraceEntries() -> [TraceEntry] {
        var entries: [TraceEntry] = []
        for msg in viewModel.messages {
            switch msg.role {
            case .user:
                let text = msg.content.compactMap {
                    if case let .text(t) = $0 { return t.text } else { return nil }
                }.joined()
                if !text.isEmpty { entries.append(.user(content: text)) }

            case .assistant:
                let text = msg.content.compactMap {
                    if case let .text(t) = $0 { return t.text } else { return nil }
                }.joined()
                let reasoning = msg.content.compactMap {
                    if case let .thinking(t) = $0 { return t.thinking } else { return nil }
                }.joined()
                let toolCalls = msg.content.compactMap {
                    if case let .toolCall(tc) = $0 { return tc } else { return nil }
                }
                for tc in toolCalls {
                    let data = try? JSONEncoder().encode(tc.arguments)
                    let argStr = data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                    entries.append(.toolCall(name: tc.name, arguments: argStr))
                }
                if !text.isEmpty || !reasoning.isEmpty {
                    entries.append(.assistant(content: text, reasoning: reasoning.isEmpty ? nil : reasoning))
                }

            case .tool:
                let text = msg.content.compactMap {
                    if case let .text(t) = $0 { return t.text } else { return nil }
                }.joined()
                entries.append(.toolResult(name: msg.toolName ?? "tool", content: text))

            case .system:
                break
            }
        }
        return entries
    }

    private func traceSubtitle(entries: [TraceEntry]) -> String {
        let n = entries.filter { if case .toolCall = $0 { return true } else { return false } }.count
        if n == 0 { return "No tool calls yet" }
        return "\(n) tool call\(n == 1 ? "" : "s")"
    }
}

// MARK: - Trace Entry

enum TraceEntry {
    case user(content: String)
    case assistant(content: String, reasoning: String?)
    case toolCall(name: String, arguments: String)
    case toolResult(name: String, content: String)
}

// MARK: - Trace Entry Row

@MainActor
private struct TraceEntryRow: View {
    let entry: TraceEntry
    @State private var isExpanded = false

    var body: some View {
        switch entry {
        case let .user(content):
            labeledRow(
                label: "User", systemImage: "person.crop.circle",
                content: content, accent: .secondary
            )

        case let .assistant(content, reasoning):
            assistantRow(content: content, reasoning: reasoning)

        case let .toolCall(name, arguments):
            expandableRow(label: name, systemImage: "hammer", detail: arguments)

        case let .toolResult(name, content):
            expandableRow(
                label: "\(name) result",
                systemImage: "arrow.triangle.merge",
                detail: content
            )
        }
    }

    private func labeledRow(label: String, systemImage: String, content: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(label, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
            Text(content.isEmpty ? "(empty)" : content)
                .font(.caption)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }

    private func assistantRow(content: String, reasoning: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Assistant", systemImage: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)

            if !content.isEmpty {
                Text(content)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let reasoning, !reasoning.isEmpty {
                Button {
                    withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "brain").font(.caption)
                        Text("Thinking").font(.caption.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.caption2.bold())
                            .rotationEffect(.degrees(isExpanded ? 0 : -90))
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)

                if isExpanded {
                    Text(reasoning)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func expandableRow(label: String, systemImage: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: systemImage).font(.caption)
                    Text(label).font(.caption.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption2.bold())
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                }
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Inspector Card

private struct InspectorCard<Content: View>: View {
    let title: String
    let subtitle: String
    let content: Content

    init(title: String, subtitle: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.06))
        }
    }
}

// MARK: - Color Scheme

@MainActor
private func applyColorScheme(_ scheme: String) {
    switch scheme {
    case "light": NSApp.appearance = NSAppearance(named: .aqua)
    case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
    default: NSApp.appearance = nil
    }
}
