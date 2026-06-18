import PiChat
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        NavigationSplitView {
            SessionListView()
                .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            AgentChatView()
                .navigationSplitViewColumnWidth(min: 400, ideal: 650)
        }
        .navigationSplitViewStyle(.prominentDetail)
        .onChange(of: appState.sessionService.selectedSession?.id) { _, _ in
            appState.autoTitleIfNeeded()
        }
    }
}
