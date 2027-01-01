import SwiftUI

struct LocalResultView: View {
    @EnvironmentObject private var chat: LocalChat
    let result: LocalResult
    let refine: () -> Void
    @State private var details = false
    @State private var confirming = false
    @State private var attempted = false

    var body: some View {
        if let record = chat.fileEdits.first(where: { $0.id == result.id }) {
            WebPreviewView(title: (result.path as NSString).lastPathComponent, document: result.document, source: record.proposal.after)
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 10) {
                        if attempted, let error = chat.error {
                            Text(AppText.local(error)).font(.footnote).foregroundStyle(.orange)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 16) { actions(record) }
                            VStack(spacing: 10) { actions(record) }
                        }
                    }
                    .disabled(chat.running)
                    .padding().frame(maxWidth: .infinity).background(.bar)
                }
                .interactiveDismissDisabled(chat.running)
                .sheet(isPresented: $details) {
                    FileEditReviewView(proposal: record.proposal, decision: record.decision,
                                       applying: chat.applyingEditID == record.id, error: chat.error,
                                       apply: { save() }, discard: { chat.discardEdit(record.id); details = false },
                                       inspectOnly: true)
                }
                .alert("Save these files to Library?", isPresented: $confirming) {
                    Button("Save") { save() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(result.paths.joined(separator: "\n") + "\n\nExisting versions of these files will be replaced in this chat.")
                }
        }
    }

    @ViewBuilder private func actions(_ record: TaskFileEdit) -> some View {
        Button("Details") { details = true }.accessibilityIdentifier("resultDetails")
        if record.decision != .discarded {
            Button("Describe a change", action: refine).accessibilityIdentifier("refineResult")
        }
        if record.decision == .pending {
            Button(chat.running ? "Saving…" : "Save") {
                if result.edits.count == 1 && record.proposal.kind == .create { save() }
                else { confirming = true }
            }.buttonStyle(.borderedProminent).accessibilityIdentifier("saveResult")
        } else {
            Text(record.decision == .applied ? "Saved" : "Discarded").foregroundStyle(.secondary)
                .accessibilityIdentifier("resultDecision")
        }
    }

    private func save() {
        attempted = true
        chat.saveResult(result)
    }
}
