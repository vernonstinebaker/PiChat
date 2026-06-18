import PiChat
import SwiftUI
import UniformTypeIdentifiers

struct SessionListView: View {
    @Environment(AppState.self) private var appState
    @State private var editingSession: AgentSession?
    @State private var editingTitle: String = ""
    @State private var showImporter = false
    @State private var exportURL: URL?
    @State private var showExporter = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Sessions")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    appState.newSession()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.plain)
                .help("New Session")
                Button {
                    showImporter = true
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .buttonStyle(.plain)
                .help("Import Session")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()

            List(selection: Binding(
                get: { appState.sessionService.selectedSession?.id },
                set: { id in
                    appState.sessionService.selectedSession = appState.sessionService.sessions.first { $0.id == id }
                }
            )) {
                ForEach(appState.sessionService.sessions, id: \.id) { session in
                    if editingSession?.id == session.id {
                        inlineEditRow(session)
                    } else {
                        sessionRow(session)
                    }
                }
                .onDelete { indices in
                    for index in indices {
                        appState.deleteSession(at: index)
                    }
                }
            }
            .listStyle(.inset)
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType.json]) { result in
            guard case let .success(url) = result else { return }
            Task {
                if let session = await appState.importSession(from: url) {
                    appState.sessionService.selectedSession = session
                }
            }
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportURL.flatMap { SessionExportDocument(url: $0) },
            contentType: .json,
            defaultFilename: "session.pichat"
        ) { _ in }
    }

    private func inlineEditRow(_ session: AgentSession) -> some View {
        HStack {
            TextField("Session name", text: $editingTitle, onCommit: {
                session.title = editingTitle
                editingSession = nil
            })
            .textFieldStyle(.roundedBorder)
            Button {
                editingSession = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 2)
    }

    private func sessionRow(_ session: AgentSession) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(session.title)
                    .font(.headline)
                Spacer(minLength: 8)
                streamingIndicator(for: session)
            }
            HStack(spacing: 8) {
                Text(session.updatedAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !session.messages.isEmpty {
                    Text("\(session.messages.count) messages")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button {
                editingSession = session
                editingTitle = session.title
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button {
                Task {
                    exportURL = await appState.exportSession(session)
                    showExporter = true
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button(role: .destructive) {
                if let index = appState.sessionService.sessions.firstIndex(where: { $0.id == session.id }) {
                    appState.deleteSession(at: index)
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func streamingIndicator(for session: AgentSession) -> some View {
        if appState.isSessionStreaming(session) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.75)
                .frame(width: 12, height: 12)
                .padding(.trailing, 2)
        }
    }
}

struct SessionExportDocument: FileDocument {
    let url: URL

    static var readableContentTypes: [UTType] {
        [.json]
    }

    init(url: URL) {
        self.url = url
    }

    init(configuration: ReadConfiguration) throws {
        url = URL(fileURLWithPath: "/tmp/empty")
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = try Data(contentsOf: url)
        return FileWrapper(regularFileWithContents: data)
    }
}
