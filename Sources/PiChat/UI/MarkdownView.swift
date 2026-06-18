import PiChat
import SwiftUI
import Textual

struct MarkdownView: View {
    let content: String

    var body: some View {
        StructuredText(markdown: content)
            .textual.textSelection(.enabled)
            .environment(\.openURL, OpenURLAction { url in
                NSWorkspace.shared.open(url)
                return .handled
            })
    }
}
