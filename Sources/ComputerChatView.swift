import SwiftUI
#if canImport(KeelHarness)
import KeelHarness
#endif

/// Dedicated chat view for a thread running on the user's QR-paired computer (e.g. Inkling 2 Mini).
/// Runs completely in parallel with Keel Mobile's on-device local chat so the phone stays free.
struct ComputerChatView: View {
    @EnvironmentObject private var computer: ComputerHostStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var preset = "chat"
    @State private var thinking = false
    @State private var showingThreads = false
    /// Several decisions collapse to one card; the rest open on request.
    @State private var expandsDecisions = false
    /// The activity strip shows the newest few rows until asked for the rest.
    @State private var expandsActivity = false
    @State private var reviewing: ReviewTarget?
    @State private var copiedMessageID: String?
    @State private var approving: ApprovalTarget?
    @State private var openedRow: ComputerActivityRow?

    /// The file to open first, or `nil` for the list of all of them.
    private struct ReviewTarget: Identifiable {
        let id = UUID()
        let editID: String?
    }

    private struct ApprovalTarget: Identifiable { let id: String }

    /// Something to look at in the review: waiting, or applied and undoable.
    private var hasChanges: Bool {
        let edits = computer.activeThread?.staged_edits ?? []
        return !ComputerReviews.waiting(edits).isEmpty || !ComputerReviews.applied(edits).isEmpty
    }

    private var isRunning: Bool {
        if computer.streaming { return true }
        guard let status = computer.activeThread?.status else { return false }
        return status == "running" || status == "waiting_approval"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                headerBanner
                awayBand
                if let statusLine = computer.turnStatusLine {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.mini)
                        Text(AppText.local(statusLine))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .background(KeelStyle.surface.opacity(0.4))
                    .accessibilityIdentifier("computerTurnStatus")
                }
                planBand
                activityBand
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if let thread = computer.activeThread {
                                ForEach(thread.messages) { msg in
                                    messageBubble(msg)
                                }
                            } else if computer.pendingPrompt == nil {
                                emptyState
                            }
                            if let pending = computer.pendingPrompt {
                                pendingMessageBubble(pending)
                            }
                            if computer.activeThread != nil {
                                if !computer.streamingThinking.isEmpty {
                                    Text(computer.streamingThinking)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .padding(10)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 12))
                                }
                                if !computer.streamingText.isEmpty {
                                    ChatMessageContent(text: computer.streamingText)
                                        .equatable()
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(12)
                                        .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 14))
                                }
                            }
                            Color.clear.frame(height: 1).id("computer-bottom")
                        }
                        .padding()
                    }
                    .onChange(of: computer.streamingText) { _, _ in
                        withAnimation { proxy.scrollTo("computer-bottom", anchor: .bottom) }
                    }
                    .onChange(of: computer.pendingPrompt) { _, _ in
                        withAnimation { proxy.scrollTo("computer-bottom", anchor: .bottom) }
                    }
                    .onChange(of: computer.activeThread?.messages.count) { _, _ in
                        withAnimation { proxy.scrollTo("computer-bottom", anchor: .bottom) }
                    }
                }
                if let error = computer.error {
                    HStack {
                        Image(systemName: "exclamationmark.triangle")
                        Text(AppText.local(error)).font(.footnote)
                        Spacer()
                        Button { computer.error = nil } label: { Image(systemName: "xmark") }
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
                decisionBar
                composerBar
            }
            .onChange(of: computer.activeThread?.id) { _, _ in
                expandsDecisions = false
                expandsActivity = false
                if let p = computer.activeThread?.app_preset { preset = p }
            }
            .background(KeelStyle.background)
            .navigationTitle(computer.activeThread?.title ?? computer.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if hasChanges {
                        Button {
                            reviewing = ReviewTarget(editID: nil)
                        } label: {
                            Image(systemName: "plusminus")
                        }
                        .accessibilityLabel("Changed files")
                        .accessibilityIdentifier("computerChangedFiles")
                    }
                    Button {
                        showingThreads = true
                    } label: {
                        Image(systemName: "list.bullet")
                    }
                    .accessibilityLabel("Computer threads")
                    Button {
                        Task { _ = await computer.createThread(preset: preset) }
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("New computer chat")
                }
            }
            .sheet(isPresented: $showingThreads) {
                NavigationStack {
                    List {
                        ForEach(computer.sessionRows) { row in
                            Button {
                                showingThreads = false
                                Task { await computer.openThread(id: row.id) }
                            } label: {
                                MachineSessionRowView(row: row)
                            }
                            .listRowBackground(KeelStyle.surface)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .background(KeelStyle.background)
                    .navigationTitle(computer.displayName)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingThreads = false }
                        }
                    }
                }
            }
            .sheet(item: $reviewing) { ComputerReviewView(opening: $0.editID) }
            .sheet(item: $openedRow) { ComputerToolResultView(row: $0) }
            .fullScreenCover(item: $approving) { ComputerApprovalView(opening: $0.id) }
            .task {
                if computer.openSessionListOnAppear {
                    computer.openSessionListOnAppear = false
                    showingThreads = true
                }
                await computer.refresh(silent: true)
            }
        }
    }

    /// One line about what happened while the app was closed. Opens the session
    /// it names first.
    @ViewBuilder private var awayBand: some View {
        if let digest = computer.awayDigest {
            HStack(spacing: 8) {
                Button {
                    computer.dismissAwayDigest()
                    if computer.activeThread?.id != digest.threadID {
                        Task { await computer.openThread(id: digest.threadID) }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("While you were away")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(digest.line)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("computerAwayDigest")
                Button { computer.dismissAwayDigest() } label: {
                    Image(systemName: "xmark").font(.caption2).frame(width: 32, height: 32)
                }
                .foregroundStyle(.secondary)
                .accessibilityLabel("Hide")
                .accessibilityIdentifier("computerAwayDismiss")
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
            .background(KeelStyle.accent.opacity(0.12))
        }
    }

    private var headerBanner: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(computer.online ? KeelStyle.accent : .orange)
                .frame(width: 8, height: 8)
            Text("\(computer.displayName) · \(computer.modelLabel)")
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Spacer()
            if computer.activeThread == nil {
                Menu {
                    Button("Chat") { preset = "chat" }
                    Button("Work") { preset = "general" }
                    Button("Code") { preset = "code" }
                } label: {
                    Text(preset == "general" ? "Work" : preset.capitalized)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(KeelStyle.surface, in: Capsule())
                }
            }
            if let folder = computer.currentFolder(newChatPreset: preset) {
                folderChip(folder)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(KeelStyle.surface.opacity(0.6))
    }

    /// Which folder on the computer this Work/Code chat works in; tap to switch.
    @ViewBuilder
    private func folderChip(_ folder: String) -> some View {
        let name = ComputerFolderChoice.displayName(folder)
        let label = Label(name, systemImage: "folder")
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(KeelStyle.surface, in: Capsule())
        if computer.folders.isEmpty {
            label
                .accessibilityLabel("Folder on computer: \(name)")
        } else {
            Menu {
                ForEach(computer.folders) { option in
                    Button {
                        Task { await computer.chooseFolder(option) }
                    } label: {
                        if option.path == folder {
                            Label(option.name, systemImage: "checkmark")
                        } else {
                            Text(option.name)
                        }
                    }
                }
            } label: {
                label
            }
            .disabled(isRunning)
            .accessibilityLabel("Folder on computer: \(name)")
            .accessibilityIdentifier("computer-folder-menu")
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Running on \(computer.displayName)", systemImage: "desktopcomputer")
                .font(.headline)
            Text("Send a heavy coding, research, or everyday task to \(computer.modelLabel). You can close this screen and keep using your \(KeelDevice.name)’s local model while your computer works in the background.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func messageBubble(_ msg: ComputerMessage) -> some View {
        let isUser = msg.role == "user"
        return VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
            if let thinkingText = msg.thinking, !thinkingText.isEmpty {
                DisclosureGroup("Reasoning") {
                    Text(thinkingText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            }
            messageText(msg.content, isUser: isUser)
                .textSelection(.enabled)
                .padding(12)
                .background(
                    isUser ? KeelStyle.accent.opacity(0.22) : KeelStyle.surface,
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
            if !isUser && !msg.content.isEmpty {
                let copied = copiedMessageID == msg.id
                Button {
                    // Pasteboard sync can block for seconds on slow hosts;
                    // the chat must never wait on it.
                    let text = msg.content
                    Task.detached(priority: .userInitiated) { UIPasteboard.general.string = text }
                    copiedMessageID = msg.id
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(2))
                        if copiedMessageID == msg.id { copiedMessageID = nil }
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? "Copied" : "Copy reply")
                .accessibilityIdentifier("computerCopyReply-\(msg.id)")
            }
        }
    }

    /// Shown as soon as Send is tapped, before the host has answered.
    private func pendingMessageBubble(_ text: String) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(text)
                .textSelection(.enabled)
                .padding(12)
                .background(
                    KeelStyle.accent.opacity(0.22),
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .frame(maxWidth: .infinity, alignment: .trailing)
            Text("Sending…")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("computerPendingMessage")
    }

    /// Assistant replies from the computer get the same Markdown rendering as
    /// on-device chat (code boxes, quotes, lists, tables). User text stays literal.
    @ViewBuilder
    private func messageText(_ content: String, isUser: Bool) -> some View {
        if isUser {
            Text(content)
        } else {
            ChatMessageContent(text: content).equatable()
        }
    }

    /// Short requests can be answered here. A longer one has to be opened first,
    /// because the card doesn't show all of it.
    private func approvalCard(_ approval: ComputerApproval) -> some View {
        let card = approval.card
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(approval.askedInAppLanguage(hostName: computer.displayName), systemImage: "checkmark.shield")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                Spacer(minLength: 8)
                Button("Details") { approving = ApprovalTarget(id: approval.id) }
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("computerApprovalDetails-\(approval.id)")
            }
            Text(card.text)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
            HStack(spacing: 10) {
                if card.isWhole {
                    Button("Allow once") { answer(approval, "allow_once") }
                        .buttonStyle(.borderedProminent)
                    if approval.canAllowAlways {
                        Button("Always") { answer(approval, "allow_always") }
                            .buttonStyle(.bordered)
                    }
                } else {
                    Button("Review") { approving = ApprovalTarget(id: approval.id) }
                        .buttonStyle(.borderedProminent)
                }
                Button("Deny", role: .destructive) { answer(approval, "deny") }
                    .buttonStyle(.bordered)
            }
            .controlSize(.small)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.orange.opacity(0.5)))
    }

    private func answer(_ approval: ComputerApproval, _ decision: String) {
        Task {
            if let problem = await computer.respondApproval(approval, decision: decision) {
                computer.error = problem
            }
        }
    }

    /// Names the file and the size of the change. Deciding happens in the
    /// review, where the whole change can be read first.
    private func editCard(_ edit: ComputerStagedEdit) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(edit.path)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .truncationMode(.middle)
                Text(AppText.local(edit.verdict))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Review") { reviewing = ReviewTarget(editID: edit.id) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityLabel("Review \(edit.path)")
                .accessibilityIdentifier("computerReviewEdit-\(edit.id)")
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    /// The model's own checklist, when it wrote one. Absent for a host that
    /// never sends `plan`, or a model that never called `todo_write` — nothing
    /// is invented to fill the space.
    @ViewBuilder private var planBand: some View {
        let steps = ComputerPlan.steps(from: computer.activeThread?.plan)
        if !steps.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Plan")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(ComputerPlan.progressLine(steps) ?? "")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                }
                ForEach(Array(ComputerPlan.window(steps))) { step in planRow(step) }
            }
            .padding(.horizontal)
            .padding(.vertical, 7)
            .background(KeelStyle.surface.opacity(0.5))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("computerPlanBand")
        }
    }

    private func planRow(_ step: ComputerPlanStep) -> some View {
        HStack(spacing: 7) {
            Group {
                switch step.state {
                case .done:
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(KeelStyle.accent)
                case .current:
                    Circle()
                        .strokeBorder(KeelStyle.accent, lineWidth: 2)
                        .frame(width: 8, height: 8)
                case .upcoming:
                    Circle()
                        .strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1.5)
                        .frame(width: 8, height: 8)
                }
            }
            .frame(width: 10)
            Text(step.title)
                .font(.caption2.weight(step.isCurrent ? .semibold : .regular))
                .lineLimit(1)
                .foregroundStyle(step.state == .upcoming ? .secondary : .primary)
            Spacer(minLength: 4)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(step.isCurrent ? "In progress" : "")
    }

    /// What the computer has done in this session, as rows rather than one
    /// spinner: a turn with a dozen tool calls used to look like one.
    @ViewBuilder private var activityBand: some View {
        let rows = computer.activity
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { expandsActivity.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("Activity")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if let line = ComputerActivity.summaryLine(rows) {
                            Text(line).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if rows.count > ComputerActivity.collapsedRows {
                            Text(expandsActivity ? "Show less" : "Show all")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(KeelStyle.accent)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("computerActivityToggle")
                if expandsActivity {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(rows) { activityRow($0) }
                        }
                    }
                    .frame(maxHeight: 200)
                } else {
                    ForEach(ComputerActivity.collapsed(rows)) { activityRow($0) }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 7)
            .background(KeelStyle.surface.opacity(0.5))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("computerActivityBand")
        }
    }

    @ViewBuilder private func activityRow(_ row: ComputerActivityRow) -> some View {
        if row.result == nil {
            activityLine(row).accessibilityElement(children: .combine)
        } else {
            Button { openedRow = row } label: {
                activityLine(row).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the result")
            .accessibilityIdentifier("computerActivityRow-\(row.id)")
        }
    }

    private func activityLine(_ row: ComputerActivityRow) -> some View {
        HStack(spacing: 7) {
            Group {
                if row.running {
                    ProgressView().controlSize(.mini)
                } else if row.failed {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(KeelStyle.detail)
                } else {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(KeelStyle.accent)
                }
            }
            .frame(width: 10)
            Text(row.summary)
                .font(.system(.caption2, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(row.failed ? KeelStyle.detail : .secondary)
            Spacer(minLength: 4)
            if let duration = ComputerActivity.durationText(row.durationMS) {
                Text(duration)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if row.result != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The one thing the phone must not make you hunt for: what the computer is
    /// waiting on. Pinned above the composer and out of the transcript, so a
    /// decision is never a scroll position.
    @ViewBuilder private var decisionBar: some View {
        let queue = ComputerDecisions.pending(
            approvals: computer.activeThread?.pending_approvals ?? [],
            edits: computer.activeThread?.staged_edits ?? []
        )
        if !queue.isEmpty {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Label(ComputerDecisions.waitingLabel(queue.count) ?? "", systemImage: "hand.raised.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(KeelStyle.detail)
                    Spacer()
                    if ComputerDecisions.isExpandable(queue.count) {
                        Button(expandsDecisions ? "Show one" : "Show all") {
                            withAnimation(.easeOut(duration: 0.18)) { expandsDecisions.toggle() }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(KeelStyle.accent)
                        .accessibilityIdentifier("computerDecisionsToggle")
                    }
                }
                if expandsDecisions {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(queue) { decision in decisionCard(decision) }
                        }
                    }
                    .frame(maxHeight: 300)
                } else if let first = queue.first {
                    decisionCard(first)
                }
            }
            .padding(.horizontal)
            .padding(.top, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("computerDecisionBar")
        }
    }

    @ViewBuilder private func decisionCard(_ decision: ComputerDecision) -> some View {
        switch decision.kind {
        case .approval:
            if let approval = decision.approval { approvalCard(approval) }
        case .edit:
            if let edit = decision.edit { editCard(edit) }
        }
    }

    private var composerBar: some View {
        HStack(spacing: 8) {
            Button {
                thinking.toggle()
            } label: {
                Image(systemName: thinking ? "brain.head.profile.fill" : "brain.head.profile")
                    .foregroundStyle(thinking ? KeelStyle.accent : .secondary)
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel(thinking ? "Thinking on" : "Thinking off")
            TextField("Ask \(computer.displayName)…", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 18))
            if isRunning {
                Button {
                    Task { await computer.stopActiveTurn() }
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.orange)
                }
                .accessibilityLabel("Stop computer task")
            } else if computer.sending {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 36, height: 36)
                    .accessibilityLabel("Sending to computer")
            } else {
                Button {
                    let text = draft
                    draft = ""
                    Task {
                        let sent = await computer.send(
                            prompt: text,
                            preset: preset,
                            enableThinking: thinking
                        )
                        if !sent, draft.isEmpty {
                            draft = text
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .secondary : KeelStyle.accent)
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send to computer")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(KeelStyle.background)
    }

    @ViewBuilder
    private func statusPill(_ status: String, approvals: Int) -> some View {
        if approvals > 0 || status == "waiting_approval" {
            Text("Needs approval")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.orange.opacity(0.2), in: Capsule())
                .foregroundStyle(.orange)
        } else if status == "running" {
            Text("Running")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(KeelStyle.accent.opacity(0.2), in: Capsule())
                .foregroundStyle(KeelStyle.accent)
        } else if status == "error" {
            Text("Error")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.red.opacity(0.2), in: Capsule())
                .foregroundStyle(.red)
        }
    }
}
