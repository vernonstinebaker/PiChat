import PiChat
import SwiftUI

struct TypingIndicatorView: View {
    @State private var animating = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0 ..< 3, id: \.self) { index in
                Circle()
                    .fill(.secondary)
                    .frame(width: 6, height: 6)
                    .scaleEffect(animating ? 1.0 : 0.5)
                    .opacity(animating ? 0.8 : 0.3)
                    .animation(
                        .easeInOut(duration: 0.6).repeatForever().delay(Double(index) * 0.15),
                        value: animating
                    )
            }
        }
        .onAppear { animating = true }
        .onDisappear { animating = false }
    }
}

struct ThinkingBubble: View {
    let content: String
    var copyText: String = ""
    var collapsible: Bool = true
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if !collapsible || isExpanded {
                expandedContent
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background { backgroundShape }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("chat.thinkingBubble")
    }

    private var header: some View {
        HStack(spacing: 6) {
            if collapsible {
                collapseButton
            } else {
                staticHeader
            }
        }
    }

    private var collapseButton: some View {
        Button {
            withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "brain")
                    .font(.caption)
                Text("Thinking")
                    .font(.caption)
                    .fontWeight(.medium)
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.caption2.bold())
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
            }
            .foregroundStyle(.secondary)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.thinkingToggle")
    }

    private var staticHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "brain")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Thinking")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private var expandedContent: some View {
        CopyableBubbleContent(copyText: copyText) {
            Text(content)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(8)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 8))
        .transition(.opacity)
    }

    private var backgroundShape: some View {
        Rectangle()
            .fill(Material.regularMaterial.opacity(0.5))
            .clipShape(.rect(cornerRadius: 16))
    }
}

struct CopyButton: View {
    let text: String
    var tint: Color = .secondary
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                .font(.caption2)
                .foregroundStyle(copied ? .green : tint)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(copied)
    }
}

struct CopyableBubbleContent<Content: View>: View {
    let copyText: String
    private let content: () -> Content
    private let copyButtonTopOffset: CGFloat = -4

    init(copyText: String, @ViewBuilder content: @escaping () -> Content) {
        self.copyText = copyText
        self.content = content
    }

    var body: some View {
        content()
            .padding(.trailing, copyText.isEmpty ? 0 : 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topTrailing) {
                if !copyText.isEmpty {
                    CopyButton(text: copyText)
                        .offset(y: copyButtonTopOffset)
                }
            }
    }
}
