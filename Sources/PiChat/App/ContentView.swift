import PIChat
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @State private var showSettings = false
    @State private var columnVisibility = NavigationSplitViewVisibility.detailOnly

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SessionListView()
                .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } content: {
            if let session = appState.selectedSession {
                ChatView(viewModel: session.viewModel)
                    .navigationSplitViewColumnWidth(min: 400, ideal: 600)
            }
        } detail: {
            if let session = appState.selectedSession {
                AgentTraceView(
                    messages: session.viewModel.messages,
                    streamingToolCalls: session.viewModel.streamingToolCalls,
                    streamingToolResults: session.viewModel.streamingToolResults
                )
                .navigationSplitViewColumnWidth(min: 220, ideal: 280)
            }
        }
        .navigationSplitViewStyle(.prominentDetail)
        .toolbar(id: "main") {
            ToolbarItem(id: "trace", placement: .automatic) {
                Button {
                    withAnimation {
                        columnVisibility = columnVisibility == .all ? .detailOnly : .all
                    }
                } label: {
                    Image(systemName: "sidebar.trailing")
                }
                .help("Toggle Trace")
            }
            ToolbarItem(id: "settings", placement: .primaryAction) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .frame(minWidth: 400, minHeight: 350)
        }
    }
}
