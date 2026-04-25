import PIChat
import SwiftUI

struct SessionListView: View {
    @Environment(AppState.self) private var appState
    @State private var editingSession: AgentSession?
    @State private var editingTitle: String = ""

    var body: some View {
        List(selection: Binding(
            get: { appState.selectedSession?.id },
            set: { id in
                appState.selectedSession = appState.sessions.first { $0.id == id }
            }
        )) {
            ForEach(appState.sessions, id: \.id) { session in
                if editingSession?.id == session.id {
                    HStack {
                        TextField("Session name", text: $editingTitle, onCommit: {
                            session.title = editingTitle
                            editingSession = nil
                        })
                        .textFieldStyle(.roundedBorder)
                        .onExitCommand {
                            editingSession = nil
                        }
                    }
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
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    appState.newSession()
                } label: {
                    Image(systemName: "square.and.pencil")
                }
            }
        }
        .navigationTitle("Sessions")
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
