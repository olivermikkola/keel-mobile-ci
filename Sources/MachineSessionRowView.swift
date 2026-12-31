import SwiftUI

/// One paired-computer session in the menu. Two lines, like a mail row: what
/// the work is, then where it works and how long ago it moved. The trailing
/// word only appears when the session wants something, so a quiet list stays
/// quiet.
struct MachineSessionRowView: View {
    let row: ComputerSessionRow

    private var dot: Color {
        switch row.state {
        case .needsYou, .failed: return KeelStyle.detail
        case .running: return KeelStyle.accent
        case .idle: return Color.secondary.opacity(0.4)
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Circle().fill(dot).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.subheadline)
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                Text("\(row.fact) · \(row.age)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if let word = row.statusWord {
                Text(AppText.local(word))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(row.state == .running ? KeelStyle.accent : KeelStyle.detail)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.title), \(row.fact), \(row.age)")
        .accessibilityValue(row.statusWord ?? "")
    }
}