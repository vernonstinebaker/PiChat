import PIChat
import SwiftUI

struct CodeBlockView: View {
    let content: String

    var body: some View {
        let parsed = CodeBlockParser.parse(content)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(parsed.blocks.indices, id: \.self) { index in
                let block = parsed.blocks[index]
                switch block.kind {
                case .text:
                    Text(block.content)
                        .textSelection(.enabled)
                case .inlineCode:
                    Text(block.content)
                        .font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(.pink)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: .rect(cornerRadius: 4))
                case let .code(language):
                    VStack(alignment: .leading, spacing: 0) {
                        if !language.isEmpty {
                            HStack {
                                Text(language)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(block.content, forType: .string)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.caption2)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.quaternary.opacity(0.5))
                        }
                        Text(block.content)
                            .font(.system(.subheadline, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(10)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.3), in: .rect(cornerRadius: 8))
                    .padding(.vertical, 4)
                }
            }
        }
    }
}
