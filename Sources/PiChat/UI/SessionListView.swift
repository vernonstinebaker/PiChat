import PIChat
import SwiftUI

struct SessionListView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState

        List(selection: Binding(
            get: { appState.selectedSession?.id },
            set: { id in
                appState.selectedSession = appState.sessions.first { $0.id == id }
            }
        )) {
            ForEach(appState.sessions, id: \.id) { session in
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.title)
                        .font(.headline)
                    Text(session.updatedAt, style: .relative)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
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
}
