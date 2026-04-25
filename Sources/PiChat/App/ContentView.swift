import PIChat
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @State private var showSettings = false
    @State private var showTrace = false

    var body: some View {
        NavigationSplitView {
            SessionListView()
        } content: {
            if let session = appState.selectedSession {
                ChatView(viewModel: session.viewModel)
            }
        } detail: {
            if let session = appState.selectedSession {
                AgentTraceView(
                    messages: session.viewModel.messages,
                    streamingToolCalls: session.viewModel.streamingToolCalls,
                    streamingToolResults: session.viewModel.streamingToolResults
                )
            }
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    showTrace.toggle()
                } label: {
                    Image(systemName: "sidebar.trailing")
                }
                .help("Toggle Trace")
            }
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
        }
    }
}
