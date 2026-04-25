import PIChat
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        NavigationSplitView {
            SessionListView()
        } detail: {
            ChatView()
        }
        .navigationSplitViewStyle(.balanced)
    }
}
