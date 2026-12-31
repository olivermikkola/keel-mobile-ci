import SwiftUI
#if canImport(KeelHarness)
import KeelHarness
#endif

/// The files a paired computer wants to change, and those it has changed.
/// Opened from a decision and closed when the last one is decided; it is not a
/// place to browse code.
struct ComputerReviewView: View {
    @EnvironmentObject private var computer: ComputerHostStore
    @Environment(\.dismiss) private var dismiss
    /// Holds the open file, so the list is one step back from it.
    @State private var path: [String]
    /// The versions the question named: the only ones Apply all may act on.
    @State private var applyingAll: [ComputerStagedEdit]?
    @State private var working = false
    @State private var problem: String?

    /// Opens on one file, or on the list when `id` is `nil`.
    init(opening id: String?) {
        _path = State(initialValue: id.map { [$0] } ?? [])
    }

    private var edits: [ComputerStagedEdit] { computer.activeThread?.staged_edits ?? [] }
    private var waiting: [ComputerStagedEdit] { ComputerReviews.waiting(edits) }
    private var applied: [ComputerStagedEdit] { ComputerReviews.applied(edits) }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !waiting.isEmpty {
                    Section("To review") { ForEach(waiting) { row($0) } }
                }
                if !applied.isEmpty {
                    Section("Applied") { ForEach(applied) { row($0) } }
                }
            }
            .overlay {
                if waiting.isEmpty, applied.isEmpty {
                    ContentUnavailableView("No changed files", systemImage: "doc")
                }
            }
            .scrollContentBackground(.hidden)
            .background(KeelStyle.background)
            .safeAreaInset(edge: .bottom) { applyAllBar }
            .alert(
                "Apply all \(applyingAll?.count ?? 0)?",
                isPresented: Binding(get: { applyingAll != nil }, set: { if !$0 { applyingAll = nil } }),
                presenting: applyingAll
            ) { reviewed in
                Button("Apply all") { applyAll(reviewed) }
                Button("Cancel", role: .cancel) {}
            } message: { reviewed in
                Text(ComputerReviews.applyAllConsequence(reviewed))
            }
            .navigationTitle("Changed files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { closeButton }
            .navigationDestination(for: String.self) { id in
                Group {
                    if let edit = edits.first(where: { $0.id == id }) {
                        ComputerFileReviewView(edit: edit) { advance(after: id) }
                    } else {
                        ContentUnavailableView("This change is gone", systemImage: "doc")
                    }
                }
                // A new file starts at the top, without the last one's error.
                .id(id)
                .background(KeelStyle.background)
                .toolbar { closeButton }
            }
        }
    }

    private func row(_ edit: ComputerStagedEdit) -> some View {
        NavigationLink(value: edit.id) {
            VStack(alignment: .leading, spacing: 3) {
                Text(edit.path)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .truncationMode(.middle)
                Text(AppText.local(edit.verdict))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .listRowBackground(KeelStyle.surface)
        .accessibilityIdentifier("computerReviewRow-\(edit.id)")
    }

    /// Only for several files, and only when the computer can take them at once.
    @ViewBuilder private var applyAllBar: some View {
        let offered = waiting.count > 1 && computer.info?.canApplySeveralEdits == true
        if offered || problem != nil {
            VStack(spacing: 8) {
                if let problem {
                    Label(AppText.local(problem), systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(KeelStyle.detail)
                        .accessibilityIdentifier("computerApplyAllProblem")
                }
                if offered {
                    if let reason = computer.editsBlockedReason {
                        Text(AppText.local(reason)).font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Apply all \(waiting.count)") { applyingAll = waiting }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(working || computer.editsBlockedReason != nil)
                        .accessibilityIdentifier("computerApplyAll")
                }
            }
            .frame(maxWidth: .infinity)
            .padding()
            .background(KeelStyle.surface)
        }
    }

    private func applyAll(_ reviewed: [ComputerStagedEdit]) {
        guard !working else { return }
        working = true
        problem = nil
        Task {
            problem = await computer.applyAllEdits(reviewed)
            working = false
            if problem == nil, waiting.isEmpty { dismiss() }
        }
    }

    private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button("Close") { dismiss() }
                .accessibilityIdentifier("computerReviewClose")
        }
    }

    private func advance(after id: String) {
        if let next = ComputerReviews.next(after: id, in: edits) {
            path = [next]
        } else {
            dismiss()
        }
    }
}

private struct ComputerFileReviewView: View {
    @EnvironmentObject private var computer: ComputerHostStore
    let edit: ComputerStagedEdit
    let decided: () -> Void
    @State private var review: ComputerReview?
    /// The version `review` was built from: the only one Apply may act on.
    @State private var shown: ComputerStagedEdit?
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(edit.path)
                        .font(.headline)
                        .textSelection(.enabled)
                    Text(AppText.local(edit.verdict))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                    ForEach(review?.notes ?? [], id: \.self) { note in
                        Label(note, systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
                if let review {
                    ForEach(review.hunks) { hunk in
                        if let title = hunk.title {
                            Text(title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal)
                                .padding(.top, 14)
                                .padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(hunk.lines) { lineRow($0) }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
            .padding(.bottom, 12)
        }
        .accessibilityIdentifier("computerReviewChanges")
        .safeAreaInset(edge: .bottom) { decisionButtons }
        .navigationTitle((edit.path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: edit) {
            let current = edit
            let built = await Task.detached(priority: .userInitiated) {
                ComputerReviews.review(current)
            }.value
            guard !Task.isCancelled else { return }
            review = built
            shown = current
        }
    }

    @ViewBuilder private var decisionButtons: some View {
        VStack(spacing: 8) {
            if let problem {
                Label(AppText.local(problem), systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(KeelStyle.detail)
                    .accessibilityIdentifier("computerReviewProblem")
            }
            if !edit.isPending {
                Text(AppText.local(settledText))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("computerReviewSettled")
                if canUndo {
                    blockedNote
                    Button("Undo") { decide("undo") }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .disabled(cannotDecide)
                        .accessibilityIdentifier("computerReviewUndo")
                }
            } else {
                blockedNote
                HStack(spacing: 12) {
                    Button("Discard", role: .destructive) { decide("discard") }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("computerReviewDiscard")
                    Button("Apply") { decide("apply") }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("computerReviewApply")
                }
                .controlSize(.large)
                .disabled(cannotDecide)
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(KeelStyle.surface)
    }

    private var cannotDecide: Bool {
        working || shown != edit || computer.editsBlockedReason != nil
    }

    private var canUndo: Bool {
        edit.status.lowercased() == "applied" && computer.info?.canUndoEdits == true
    }

    private var settledText: String {
        switch edit.status.lowercased() {
        case "applied": return "Applied"
        case "reverted": return "Undone"
        case "discarded": return "Discarded"
        default: return "No longer waiting"
        }
    }

    @ViewBuilder private var blockedNote: some View {
        if let reason = computer.editsBlockedReason {
            Text(AppText.local(reason))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("computerReviewBlocked")
        }
    }

    private func decide(_ action: String) {
        guard let shown, !working else { return }
        working = true
        problem = nil
        Task {
            problem = await computer.resolveEdit(shown, action: action)
            working = false
            // After Undo the screen stays, to say that it worked.
            if problem == nil, action != "undo" { decided() }
        }
    }

    private func lineRow(_ line: ComputerReviewLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let number = line.newNumber ?? line.oldNumber {
                Text(String(number))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 34, alignment: .trailing)
            }
            Text(sign(line.kind)).foregroundStyle(tint(line.kind))
            // Wraps: a phone has no room to scroll sideways through code.
            VStack(alignment: .leading, spacing: 1) {
                Text(line.text.isEmpty ? " " : line.text)
                    .textSelection(.enabled)
                if line.lacksFinalNewline {
                    Text("No line break at the end of the file")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(.caption, design: .monospaced))
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
        .background(line.kind == .context ? Color.clear : tint(line.kind).opacity(0.12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(line))
    }

    private func sign(_ kind: ComputerReviewLine.Kind) -> String {
        switch kind {
        case .context: return " "
        case .removed: return "−"
        case .added: return "+"
        }
    }

    private func tint(_ kind: ComputerReviewLine.Kind) -> Color {
        switch kind {
        case .context: return .secondary
        case .removed: return .red
        case .added: return .green
        }
    }

    private func spoken(_ line: ComputerReviewLine) -> String {
        let place = (line.newNumber ?? line.oldNumber).map { " line \($0)" } ?? ""
        let ending = line.lacksFinalNewline ? ", no line break at the end of the file" : ""
        switch line.kind {
        case .context: return "Unchanged\(place): \(line.text)"
        case .removed: return "Removed\(place): \(line.text)\(ending)"
        case .added: return "Added\(place): \(line.text)\(ending)"
        }
    }
}
