import PIChat
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @State private var showSettings = false

    var body: some View {
        NavigationSplitView {
            SessionListView()
                .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            AgentChatView()
                .navigationSplitViewColumnWidth(min: 400, ideal: 650)
        }
        .navigationSplitViewStyle(.prominentDetail)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .frame(minWidth: 420, minHeight: 320)
        }
        .onChange(of: appState.selectedSession?.id) { _, _ in
            appState.autoTitleIfNeeded()
        }
    }
}
