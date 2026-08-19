import PiChat
import SwiftUI
import Textual

struct MarkdownView: View {
    let content: String
    var isLive: Bool = false

    var body: some View {
        if isLive {
            Text(content)
                .textSelection(.enabled)
        } else {
            StructuredText(markdown: content)
                .textual.textSelection(.enabled)
                .environment(\.openURL, OpenURLAction { url in
                    NSWorkspace.shared.open(url)
                    return .handled
                })
        }
    }
}
