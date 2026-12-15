import SwiftUI

struct MCPTestResult {
    let isSuccess: Bool
    let message: String
}

struct MCPFormEntry: Identifiable, Equatable {
    var id = UUID()
    var key: String
    var value: String
}

struct MCPSubsection<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 4, height: 14)
                Text(label.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .tracking(0.55)
            }
            content
                .padding(.leading, 11)
        }
    }
}

struct MCPField<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            content
        }
    }
}

struct MCPDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
    }
}

struct MCPKeyValueRow: View {
    @Binding var key: String
    @Binding var value: String
    let keyPlaceholder: String
    let valuePlaceholder: String
    let separator: String
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField(
                "",
                text: $key,
                prompt: Text(keyPlaceholder).foregroundStyle(.tertiary)
            )
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            Text(separator)
                .foregroundStyle(.secondary)
                .font(.system(size: 13, weight: .medium))
            TextField(
                "",
                text: $value,
                prompt: Text(valuePlaceholder).foregroundStyle(.tertiary)
            )
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            Button(action: onRemove) {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
        }
    }
}
