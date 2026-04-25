import PIChat
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @State private var showSettings = false
    @State private var showTrace = false

    var body: some View {
        NavigationSplitView(columnVisibility: column) {
            SessionListView()
                .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } content: {
            if let session = appState.selectedSession {
                ChatView(viewModel: session.viewModel, showTrace: $showTrace)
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
    }

    private var column: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { showTrace ? .all : .doubleColumn },
            set: { _ in }
        )
    }
}
