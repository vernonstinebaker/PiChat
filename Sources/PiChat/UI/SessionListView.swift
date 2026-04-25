import PIChat
import SwiftUI

struct SessionListView: View {
    @Environment(AppState.self) private var appState
    @State private var editingSession: AgentSession?
    @State private var editingTitle: String = ""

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
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()

            List(selection: Binding(
                get: { appState.selectedSession?.id },
                set: { id in
                    appState.selectedSession = appState.sessions.first { $0.id == id }
                }
            )) {
                ForEach(appState.sessions, id: \.id) { session in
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
            Text(session.title)
                .font(.headline)
            HStack(spacing: 8) {
                Text(session.updatedAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !session.viewModel.messages.isEmpty {
                    Text("\(session.viewModel.messages.count) messages")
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
            Divider()
            Button(role: .destructive) {
                if let index = appState.sessions.firstIndex(where: { $0.id == session.id }) {
                    appState.deleteSession(at: index)
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}
