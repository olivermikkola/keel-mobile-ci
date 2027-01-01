import SwiftUI
#if canImport(KeelHarness)
import KeelHarness
#endif

/// One approval on the whole screen: everything the computer wants to do, in
/// full, before saying yes. It moves on to the next approval when there is one.
struct ComputerApprovalView: View {
    @EnvironmentObject private var computer: ComputerHostStore
    @Environment(\.dismiss) private var dismiss
    @State private var id: String
    @State private var working = false
    @State private var problem: String?

    init(opening id: String) {
        _id = State(initialValue: id)
    }

    private var waiting: [ComputerApproval] { computer.activeThread?.pending_approvals ?? [] }

    var body: some View {
        NavigationStack {
            Group {
                if let approval = waiting.first(where: { $0.id == id }) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Text(approval.askedInAppLanguage(hostName: computer.displayName))
                                .font(.title2.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("computerApprovalQuestion")
                            if let folder = computer.activeThread?.workspace_path, !folder.isEmpty {
                                Label(ComputerFolderChoice.displayName(folder), systemImage: "folder")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(approval.details) { detail in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(AppText.local(detail.label))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(detail.value)
                                        .font(.system(.callout, design: .monospaced))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(12)
                                        .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 12))
                                }
                            }
                        }
                        .padding()
                    }
                    .safeAreaInset(edge: .bottom) { buttons(approval) }
                    // The next question starts at the top.
                    .id(approval.id)
                } else {
                    ContentUnavailableView(
                        "No longer waiting",
                        systemImage: "checkmark.shield",
                        description: Text("This was answered on the computer, or the work has stopped.")
                    )
                }
            }
            .background(KeelStyle.background)
            .navigationTitle(computer.activeThread?.title ?? computer.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .accessibilityIdentifier("computerApprovalClose")
                }
            }
        }
    }

    private func buttons(_ approval: ComputerApproval) -> some View {
        VStack(spacing: 10) {
            if let problem {
                Label(AppText.local(problem), systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(KeelStyle.detail)
                    .accessibilityIdentifier("computerApprovalProblem")
            }
            Button { answer(approval, "allow_once") } label: {
                Text("Allow once").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("computerApprovalAllow")
            if approval.canAllowAlways {
                Button { answer(approval, "allow_always") } label: {
                    Text("Always allow \(approval.tool) in this chat").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("computerApprovalAlways")
            }
            Button(role: .destructive) { answer(approval, "deny") } label: {
                Text("Deny").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("computerApprovalDeny")
        }
        .controlSize(.large)
        .disabled(working)
        .padding()
        .background(KeelStyle.surface)
    }

    private func answer(_ approval: ComputerApproval, _ decision: String) {
        guard !working else { return }
        working = true
        problem = nil
        Task {
            problem = await computer.respondApproval(approval, decision: decision)
            working = false
            guard problem == nil else { return }
            if let next = waiting.first(where: { $0.id != approval.id }) {
                id = next.id
            } else {
                dismiss()
            }
        }
    }
}

extension ComputerApproval {
    /// `question(hostName:)` in the app's language.
    func askedInAppLanguage(hostName: String) -> String {
        tool == "run_shell" ? String(localized: "Run this command on \(hostName)?")
            : String(localized: "Let \(hostName) use \(tool)?")
    }
}

/// What one tool call returned, opened from its activity row.
struct ComputerToolResultView: View {
    @Environment(\.dismiss) private var dismiss
    let row: ComputerActivityRow

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(row.summary)
                        .font(.system(.subheadline, design: .monospaced).weight(.medium))
                        .textSelection(.enabled)
                    Text(ComputerActivity.outcome(row))
                        .font(.footnote)
                        .foregroundStyle(row.failed ? KeelStyle.detail : .secondary)
                    Text(row.result ?? "")
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityIdentifier("computerToolResult")
                }
                .padding()
            }
            .background(KeelStyle.background)
            .navigationTitle(row.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                        .accessibilityIdentifier("computerToolResultClose")
                }
            }
        }
    }
}
