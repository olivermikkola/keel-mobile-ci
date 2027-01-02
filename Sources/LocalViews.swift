import AVKit
import SwiftUI
#if canImport(PhotosUI)
import PhotosUI
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
#if canImport(KeelHarness)
import KeelHarness
#endif

struct LocalChatView: View {
    /// The run-shortcut question, built outside the view body: as one inline
    /// expression it was too slow for the compiler to type-check.
    static func shortcutQuestion(name: String, input: String?) -> String {
        guard let input else {
            return String(localized: "Keel will open Shortcuts and run \"\(name)\".\n\nShortcuts brings you back here with the result.")
        }
        return String(localized: "Keel will open Shortcuts and run \"\(name)\" with this input:\n\n\(input)\n\nShortcuts brings you back here with the result.")
    }

    @EnvironmentObject private var models: ModelLibrary
    @EnvironmentObject private var hardware: HardwareRecommendationStore
    @EnvironmentObject private var imageModels: ImageModelStore
    @EnvironmentObject private var chat: LocalChat
    @State private var draft = ""
    @State private var livePreviewActive = false
    @State private var openedResult: LocalResult?
    @State private var followingReply = true
    @State private var awayFromLatest = false
    @State private var reviewingEditID: UUID?
    @State private var solidDraft: SolidDraft?
    @State private var openVideo: ShortVideoDraft?
    @State private var playingClip: Attachment?
    @State private var openRoom: Attachment?
    @State private var showingPublish = false
    @State private var choosingRepository = false
    @State private var pendingAttachments: [Attachment] = []
    @State private var showingFileImporter = false
    @State private var showingSchedule = false
    /// Dictation types into the message box as you speak; the mic stops it.
    @StateObject private var dictation = OfflineDictation()
    /// What the message box held when dictation started.
    @State private var dictationBase: String?
    @State private var copiedMessageID: UUID?
    /// The sent message being changed, and what the message box held before.
    @State private var editingMessageID: UUID?
    @State private var draftBeforeEdit = ""
    @State private var confirmingRetry = false
    @StateObject private var speech = ReplySpeech()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #if canImport(PhotosUI)
    @State private var showingPhotoPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    #endif
    @State private var isProcessingAttachment = false
    @State private var processingStatusText = ""
    @State private var voiceOn = false
    @ObservedObject private var intents = IntentInbox.shared
    @State private var showingCamera = false
    @State private var roomTask: UUID?
    @State private var showingScanner = false
    @State private var processingTask: Task<Void, Never>? = nil
    @State private var thinkingStarted: Date?
    @FocusState private var composing: Bool
    let chooseModel: () -> Void
    let openMenu: () -> Void

    var body: some View {
        NavigationStack {
            approvalAlerts(on: presentedSheets(on: chatScreen))
                .sheet(item: $solidDraft) { draft in
                    SolidDesignView(draft: draft) { try chat.saveDesignCopy($0) }
                }
                .sheet(item: $openRoom) { file in
                    if let room = RoomMeasurements.read(file) { RoomPlanPreview(room: room) }
                }
                .sheet(item: $playingClip) { attachment in
                    ClipPlayerView(attachment: attachment)
                }
        }
        .modifier(ReviewRequest(paused: voiceOn))
        .onChange(of: intents.startsTalking, initial: true) { _, starts in
            guard starts else { return }
            intents.startsTalking = false
            composing = false; voiceOn = true
        }
    }

    // The chat screen and its approval alerts are built in separate pieces:
    // as one modifier chain it grew past the compiler's type-check limit.
    private var chatScreen: some View {
        VStack(spacing: 0) {
            chatHeaderBanners
            transcriptScrollView
            if let previousModel = chat.memoryFailureModelID {
                memoryRecovery(previousModel: previousModel)
            } else if let error = chat.error {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        Image(systemName: chat.canContinueReply ? "pause.circle" : "exclamationmark.circle")
                        Text(AppText.local(error)).font(.footnote)
                        Spacer(minLength: 0)
                        Button { chat.error = nil } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Dismiss message")
                    }.foregroundStyle(chat.canContinueReply ? KeelStyle.accent : Color.orange)
                    if chat.canContinueReply, models.installed.contains(models.selected) {
                        Button {
                            chat.continueReply(model: models.current, path: models.path(models.current))
                        } label: {
                            Label("Continue", systemImage: "play.fill").font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .accessibilityIdentifier("continueReplyButton")
                    }
                }
                .padding(.horizontal).padding(.bottom, 12)
            } else if chat.canContinueReply, models.installed.contains(models.selected) {
                HStack(spacing: 10) {
                    Image(systemName: "pause.circle").foregroundStyle(.secondary)
                    Text(chat.continueReplyBannerText).font(.footnote).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button {
                        chat.continueReply(model: models.current, path: models.path(models.current))
                    } label: {
                        Label("Continue", systemImage: "play.fill").font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityIdentifier("continueReplyButton")
                }
                .padding(.horizontal).padding(.bottom, 12)
            }
            if let pill = chat.contextMeter.pillText, !chat.messages.isEmpty,
               chat.contextMeter.isHigh || chat.contextMeter.thermal.isElevated {
                HStack(spacing: 6) {
                    Image(systemName: chat.contextMeter.thermal.isElevated ? "thermometer.high" : "gauge.with.dots.needle.33percent")
                        .font(.caption2)
                    Text(pill)
                        .font(.caption2.monospacedDigit())
                    Spacer(minLength: 0)
                }
                .foregroundStyle(chat.contextMeter.isHigh || chat.contextMeter.thermal.isElevated ? Color.orange : Color.secondary)
                .padding(.horizontal)
                .padding(.bottom, 6)
                .accessibilityIdentifier("contextThermalPill")
            }
            LiveVisualPreviewSlot(
                draft: draft,
                enabled: livePreviewEnabled,
                active: $livePreviewActive
            )
            if voiceOn {
                VoiceBar { voiceOn = false }
            } else {
                composer
            }
        }
        .background(KeelStyle.background)
        .navigationTitle(chat.activeTitle == "New task" ? "Keel" : chat.activeTitle).navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if models.switchMode(chat.chatMode) { Task { await chat.unloadModelsNow() } }
            if chat.running, thinkingStarted == nil { thinkingStarted = Date() }
        }
        .onChange(of: chat.chatMode) { _, mode in
            // Each mode brings back the model the user last picked for it.
            if models.switchMode(mode) { Task { await chat.unloadModelsNow() } }
        }
        .onChange(of: chat.activeTaskID) { _, _ in
            speech.stop()
            openedResult = nil
            followingReply = true
            processingTask?.cancel()
            #if canImport(PhotosUI)
            selectedPhotoItem = nil
            #endif
            roomTask = nil
            solidDraft = nil
            openRoom = nil
            playingClip = nil
            openVideo = nil
            draft = ""
            livePreviewActive = false
            editingMessageID = nil
            chat.discardPendingMedia(pendingAttachments)
            pendingAttachments = []
            isProcessingAttachment = false
            composing = false
            reviewingEditID = nil
            showingPublish = false
        }
        .onChange(of: scenePhase) { _, phase in
            speech.sceneDidChange(phase)
            dictation.sceneDidChange(phase)
        }
        .onChange(of: dictation.text) { before, spoken in
            // The last result comes after the microphone closed: it must not undo an edit made meanwhile.
            if let base = dictationBase, dictation.recording || draft == OfflineDictation.merged(base: base, spoken: before) { draft = OfflineDictation.merged(base: base, spoken: spoken) }
        }
        .onChange(of: dictation.active) { _, active in
            if !active { dictationBase = nil }
        }
        .onChange(of: dictation.error) { _, message in
            if let message { chat.error = message }
        }
        .onChange(of: chat.running) { _, running in
            if running {
                speech.stop()
                dictation.stop()
                if thinkingStarted == nil { thinkingStarted = Date() }
            } else {
                thinkingStarted = nil
            }
        }
        .onChange(of: chat.composerFocusRequests) { _, _ in composing = true }
        .onChange(of: chat.incomingDraftPrompt) { _, incoming in
            guard let incoming else { return }
            draft = incoming
            chat.incomingDraftPrompt = nil
        }
        .onChange(of: chat.incomingSharedFileURL) { _, incomingURL in
            guard let incomingURL else { return }
            handleImportedFile(incomingURL)
            chat.incomingSharedFileURL = nil
        }
        .onAppear {
            if let incoming = chat.incomingDraftPrompt {
                draft = incoming
                chat.incomingDraftPrompt = nil
            }
            if let incomingURL = chat.incomingSharedFileURL {
                handleImportedFile(incomingURL)
                chat.incomingSharedFileURL = nil
            }
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                handleImportedFile(url)
            case .failure(let error):
                chat.error = error.localizedDescription
            }
        }
        #if canImport(PhotosUI)
        .photosPicker(isPresented: $showingPhotoPicker, selection: $selectedPhotoItem, matching: .any(of: [.images, .videos]))
        .onChange(of: selectedPhotoItem) { _, item in
            if let item {
                handleSelectedPhoto(item)
            }
        }
        #endif
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: openMenu) { Image(systemName: "line.3.horizontal") }
                    .accessibilityLabel("Menu")
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    if chat.activeTitle != "New task" {
                        Text(chat.activeTitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    } else if let app = chat.activeApp, chat.repository == nil {
                        Text(AppText.local(app.title)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        Button(action: chooseModel) {
                            HStack(spacing: 4) {
                                Text(models.installed.contains(models.selected) ? models.current.name : String(localized: "Models")).font(.headline)
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain).disabled(chat.running).accessibilityIdentifier("modelPicker")
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    // Always a plain chat, like the sidebar's New chat: an app is
                    // opened from Apps, and leaving one must be one tap.
                    if chat.newChat() {
                        draft = ""
                        chat.discardPendingMedia(pendingAttachments)
                        pendingAttachments = []
                        isProcessingAttachment = false
                    }
                } label: { Image(systemName: "square.and.pencil") }
                    .accessibilityLabel("New chat").disabled(chat.running || chat.storageUnreadable)
            }
        }
    }

    /// Sheets and full-screen covers the chat screen can open.
    private func presentedSheets(on content: some View) -> some View {
        content
            .sheet(item: $openedResult) { result in
                LocalResultView(result: result) {
                    openedResult = nil
                    if draft.isEmpty { draft = "Change \(result.path): " }
                    composing = true
                }
            }
            .sheet(isPresented: $showingSchedule) {
                ScheduleTaskView(taskID: chat.activeTaskID, prompt: draft)
            }
            .fullScreenCover(isPresented: $showingCamera) {
                CameraCapture { data in handleCapturedPhoto(data) }.ignoresSafeArea()
            }
            .fullScreenCover(isPresented: Binding(get: { roomTask != nil }, set: { if !$0 { roomTask = nil } })) {
                RoomScanView { attachment in
                    guard roomTask == chat.activeTaskID, chat.repository == nil else { return }
                    pendingAttachments.append(attachment)
                }
            }
            .fullScreenCover(isPresented: $showingScanner) {
                DocumentScanner { pages in handleScannedPages(pages) }.ignoresSafeArea()
            }
            .fullScreenCover(item: $openVideo) { video in
                ShortVideoDraftView(draft: video) { change in
                    // A change is a new message: the agent edits the storyboard and renders again.
                    chat.send("Change the short video \(video.plan.path): \(change)",
                              model: models.current, path: models.path(models.current))
                }
            }
            .sheet(isPresented: Binding<Bool>(get: { reviewingEditID != nil }, set: { shown in if !shown { reviewingEditID = nil } })) {
                editReviewSheet
            }
            .sheet(isPresented: $showingPublish) {
                PublishView(chat: chat)
            }
            .sheet(isPresented: $choosingRepository) {
                NavigationStack {
                    RepositoryView { snapshot in
                        if chat.attach(snapshot) { choosingRepository = false }
                    }.toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { choosingRepository = false } }
                    }
                }
            }
    }

    /// Every approval the model can ask for while working.
    private func approvalAlerts(on content: some View) -> some View {
        content
            .alert("Keep going?", isPresented: Binding(
                get: { chat.pendingContinue != nil },
                set: { _ in }
            )) {
                Button("Keep going") { chat.decideContinue(true) }.accessibilityIdentifier("keepGoing")
                Button("Stop here", role: .cancel) { chat.decideContinue(false) }
            } message: {
                if let ask = chat.pendingContinue {
                    Text("Keel has made \(ask.calls) tool calls for this message. Let it continue for up to \(ask.more) more?")
                }
            }
            .alert("Remember this?", isPresented: Binding(
                get: { chat.pendingMemory != nil },
                set: { _ in }
            )) {
                Button("Remember") { chat.decideMemory(true) }.accessibilityIdentifier("approveMemory")
                Button("Don't save", role: .cancel) { chat.decideMemory(false) }
            } message: {
                Text("\(chat.pendingMemory?.fact ?? "")\n\nKeel will use this in future chats. You can delete it in Customize.")
            }
            .alert("Search the web?", isPresented: Binding(
                get: { chat.pendingWebSearch != nil },
                set: { _ in }
            )) {
                Button("Search") { chat.decideWebSearch(true) }
                Button("Cancel", role: .cancel) { chat.decideWebSearch(false) }
            } message: {
                Text("Send this query to \(AppText.local(chat.pendingWebSearch?.service ?? "Web search")):\n\n\(chat.pendingWebSearch?.query ?? "")")
            }
            .alert("Run this shortcut?", isPresented: Binding(
                get: { chat.pendingShortcut != nil },
                set: { _ in }
            )) {
                Button("Run") { chat.decideShortcut(true) }.accessibilityIdentifier("approveShortcut")
                Button("Cancel", role: .cancel) { chat.decideShortcut(false) }
            } message: {
                if let run = chat.pendingShortcut {
                    Text(Self.shortcutQuestion(name: run.name, input: run.input))
                }
            }
            .alert(AppText.local(chat.pendingCalendarApproval?.title ?? "Allow this action?"), isPresented: Binding(
                get: { chat.pendingCalendarApproval != nil },
                set: { _ in }
            )) {
                Button(AppText.local(chat.pendingCalendarApproval?.actionLabel ?? "Allow")) { chat.decideCalendar(true) }
                    .accessibilityIdentifier("approveCalendarAction")
                Button("Cancel", role: .cancel) { chat.decideCalendar(false) }
            } message: {
                if let item = chat.pendingCalendarApproval {
                    Text(item.details)
                }
            }
            .alert("Allow this action?", isPresented: Binding(
                get: { chat.pendingConnectorCall != nil },
                set: { _ in }
            )) {
                Button("Allow once") { chat.decideConnectorCall(.once) }
                if chat.pendingConnectorCall?.allowAlways != false {
                    Button("Always allow this tool") { chat.decideConnectorCall(.always) }
                }
                Button("Don’t allow", role: .cancel) { chat.decideConnectorCall(.deny) }
            } message: {
                if let call = chat.pendingConnectorCall {
                    Text("\(call.service) · \(call.tool)" + (call.details.isEmpty ? "" : "\n\n" + call.details)
                         + (call.reason.map { "\n\n" + $0 } ?? ""))
                }
            }
    }

    /// The file-edit review sheet, kept out of the body's modifier chain: inline,
    /// its optional preview closure pushed that chain past the compiler's
    /// type-check limit on Xcode Cloud.
    @ViewBuilder
    private var editReviewSheet: some View {
        if let id = reviewingEditID, let record = chat.fileEdits.first(where: { $0.id == id }) {
            let proposal = record.proposal
            let previewable = proposal.kind != .delete
                && FileView.kind(path: proposal.afterPath, text: proposal.after) != nil
            let preview: (() -> String)? = previewable ? { chat.previewDocument(for: proposal) } : nil
            FileEditReviewView(proposal: proposal, decision: record.decision, applying: chat.applyingEditID == id,
                               error: chat.error, apply: { chat.applyEdit(id) }, discard: { chat.discardEdit(id) },
                               preview: preview)
        }
    }

    @ViewBuilder
    private var chatHeaderBanners: some View {
        if let repository = chat.repository {
            Button { choosingRepository = true } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "folder")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(repository.repository.fullName).fontWeight(.medium)
                        Text("\(repository.branch) · \(repository.commit.prefix(7)) · \(chat.directorMode ? "Reviewed edits" : "GitHub reads")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if chat.messages.isEmpty { Image(systemName: "plus").font(.caption) }
                }.font(.subheadline).padding(.horizontal).padding(.vertical, 10).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(chat.running || !chat.messages.isEmpty)
                .accessibilityIdentifier("attachRepository")
        }
        if chat.repository != nil {
            HStack {
                Toggle(isOn: Binding(get: { chat.directorMode }, set: { _ = chat.setDirectorMode($0) })) {
                    Label(chat.directorMode ? "Director · reviewed edits" : "Enable edit proposals", systemImage: "bolt.fill")
                        .font(.caption.weight(.medium))
                }
                .disabled(chat.running)
                .toggleStyle(.button)
                .tint(KeelStyle.accent)
                .accessibilityIdentifier("directorModeToggle")
                Spacer()
            }
            .padding(.horizontal)
            .padding(.vertical, 4)
        }
        Divider()
        if chat.repository == nil, chat.fileEdits.contains(where: { $0.decision == .pending && $0.viewer == nil && !$0.isLocalDesign }) {
            HStack {
                Menu("File changes") {
                    ForEach(chat.fileEdits.filter { $0.decision == .pending }) { edit in
                        Button(edit.proposal.path) {
                            if let preview = edit.solidPreview { solidDraft = preview }
                            else if edit.viewer != nil { openedResult = LocalResult(edit, messages: chat.messages) }
                            else { reviewingEditID = edit.id }
                        }
                    }
                    Button("Apply all pending changes") { chat.applyAllLocalEdits() }
                        .accessibilityIdentifier("applyAllTaskChanges")
                }
                .font(.caption)
                .frame(minHeight: 32)
                .disabled(chat.running)
                Spacer()
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
            Divider()
        }
        if chat.repository != nil && !chat.fileEdits.isEmpty {
            HStack(spacing: 12) {
                let applied = chat.fileEdits.filter { $0.decision == .applied }.count
                let pending = chat.fileEdits.filter { $0.decision == .pending }.count
                Text("\(applied) applied · \(pending) awaiting review").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Review changes") {
                    reviewingEditID = (chat.fileEdits.first { $0.decision == .pending } ?? chat.fileEdits.last)?.id
                }.font(.caption).disabled(chat.running).accessibilityIdentifier("openTaskChanges")
            }.padding(.horizontal).padding(.vertical, 8)
            Divider()
        }
        if chat.repository != nil, (!chat.publishEdits.isEmpty || chat.publishState != nil) {
            publishBanner
            Divider()
        }
        if (models.isTransferring || imageModels.downloading),
           let snapshot = KeelLiveActivitySnapshot.current(models: models, chat: chat, imageModels: imageModels) {
            LiveStatusBannerView(snapshot: snapshot) { chooseModel() }
            Divider()
        }
    }

    @ViewBuilder
    private var transcriptScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if chat.messages.isEmpty { welcome }
                    ForEach(ConversationRow.make(chat.messages, compact: chat.repository == nil)) { row in
                        conversationRow(row)
                    }
                    if chat.running {
                        ThinkingStatusLine(phase: chat.phase, started: thinkingStarted ?? Date())
                    }
                    if !chat.messages.isEmpty, !chat.running, !models.installed.contains(models.selected),
                       chat.memoryFailureModelID == nil, chat.error == nil {
                        Divider()
                        modelSetup
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { followingReply = true }
                }
                .padding(20)
                // Measured, not taken from the last row appearing and disappearing:
                // in a lazy stack that changed the layout again and hung the app.
                .onGeometryChange(for: Bool.self) { content in
                    guard let visible = content.bounds(of: .scrollView) else { return false }
                    return content.size.height - visible.maxY > 60
                } action: { awayFromLatest = $0 }
            }
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { gesture in
                if gesture.translation.height > 12, !chat.messages.isEmpty { followingReply = false }
            })
            // Floats over the text: as an inset with its own background it drew a
            // grey bar across the screen and cut the text off mid-line.
            .overlay(alignment: .bottom) {
                if !followingReply && awayFromLatest && !chat.messages.isEmpty {
                    Button {
                        followingReply = true
                        proxy.scrollTo("bottom", anchor: .bottom)
                    } label: {
                        Label("Latest", systemImage: "arrow.down").foregroundStyle(KeelStyle.background)
                    }
                    .buttonStyle(.borderedProminent).clipShape(Capsule())
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                    .accessibilityIdentifier("jumpToLatest")
                    .padding(8)
                }
            }
            .onChange(of: chat.messages.last?.text) { _, _ in
                if followingReply { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: chat.messages.count) { _, _ in
                if chat.messages.last?.role == "user" { followingReply = true }
                if followingReply { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: chat.running) { _, _ in
                if followingReply { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    @ViewBuilder private func conversationRow(_ row: ConversationRow) -> some View {
        if row.steps.count > 1 {
            DisclosureGroup {
                ForEach(row.steps) { message in
                    if message.isToolCall == true { stepNote(for: message) }
                    else { activityRow(message) }
                }
            } label: {
                Label("Activity · \(row.steps.count) steps", systemImage: "list.bullet")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .tint(.secondary).accessibilityIdentifier("conversationActivity")
        } else if row.first.isToolCall == true {
            stepNote(for: row.first)
        } else {
            transcriptRow(for: row.first)
        }
    }

    /// What the model said before a tool call, as one quiet line; the full text is a tap away.
    private func stepNote(for message: ChatMessage) -> some View {
        DisclosureGroup {
            Text(StepNote.narration(message.text))
                .font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .strokeBorder(Color.secondary.opacity(0.7), lineWidth: 1.5)
                    .frame(width: 14, height: 14)
                Text(StepNote.summary(message.text) ?? "")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
            }
        }
        .tint(.secondary)
        .accessibilityIdentifier("stepNote")
    }

    /// A tool step as one line. The label keeps the activity text so a search
    /// can still be found by the path it read.
    private func activityRow(_ message: ChatMessage) -> some View {
        let title = message.activity ?? "Repository read"
        let busy = message.note == "Executing…" || message.note == "Reading…"
        let stopped = message.note == "Stopped"
        let failed = Self.isFailedToolNote(message.note)
        let label = stopped ? String(localized: "Skipped before running")
            : WorkLook.stepTitle(title, busy: busy, failed: failed)
        return DisclosureGroup {
            Text(message.text.isEmpty ? AppText.local(message.note ?? chat.phase) : repositoryActivityText(message.text))
                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack(spacing: 10) {
                if stopped {
                    Image(systemName: "pause.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                } else if failed {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(.orange)
                        .frame(width: 14, height: 14)
                } else {
                    Circle()
                        .strokeBorder(busy ? KeelStyle.accent : Color.secondary.opacity(0.55), lineWidth: 1.5)
                        .background(Circle().fill(busy ? Color.clear : Color.secondary.opacity(0.18)))
                        .frame(width: 14, height: 14)
                }
                Text(label)
                    .font(.subheadline)
                    .foregroundStyle(failed ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
            }
            // The label goes on the header only: on the whole DisclosureGroup it
            // also replaced the expanded result text, hiding it from VoiceOver.
            // It keeps the activity text so a search can be found by its path.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label). \(title)")
        }
        .tint(.secondary)
    }

    private static func isFailedToolNote(_ note: String?) -> Bool {
        guard let note else { return false }
        return note == "Error" || note == "Not executed" || note == "Not read" || note == "Stopped" || note == "Rejected"
    }

    private func workLook(for message: ChatMessage) -> WorkLook.Spec? {
        let path = message.edit?.proposal.afterPath ?? message.activity.flatMap(WorkLook.path(from:))
        guard let path else { return nil }
        return WorkLook.spec(path: path, study: chat.activeApp == .study)
    }

    private func resultCard(_ record: TaskFileEdit, viewer: FileView.Kind) -> some View {
        let path = record.proposal.path
        let name = (path as NSString).lastPathComponent
        let symbol = WorkLook.spec(path: path, study: viewer == .cards)?.symbol ?? "doc"
        return Button {
            openedResult = LocalResult(record, messages: chat.messages)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title2).foregroundStyle(KeelStyle.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.headline).lineLimit(2)
                    Text(AppText.local(viewer.action) + (record.unfinished == true ? " · " + String(localized: "Unfinished") : "")
                         + " · " + (record.decision == .pending ? String(localized: "Draft") : String(localized: "Saved")))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding().background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(chat.running)
        .accessibilityIdentifier("openResult")
    }

    @ViewBuilder
    private func transcriptRow(for message: ChatMessage) -> some View {
        if message.role == "tool" {
            if let edit = message.edit, edit.isLocalDesign {
                VStack(alignment: .leading) {
                    if let preview = edit.solidPreview {
                        Button { solidDraft = preview } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "cube.transparent").font(.title2).foregroundStyle(KeelStyle.accent)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(preview.title).font(.headline).lineLimit(2)
                                    Text(edit.decision == .pending ? "3D design · Draft" : "3D design · Saved")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .padding().background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 16))
                        }.buttonStyle(.plain).accessibilityIdentifier("openSolid")
                    } else {
                        Text("This design couldn’t open. Ask Keel to check the shapes and dimensions.")
                            .foregroundStyle(.secondary)
                    }
                    Button("Details") { reviewingEditID = edit.id }.font(.caption)
                }.disabled(chat.running)
            } else if let picture = message.image, message.edit == nil {
                GeneratedImageView(name: picture, caption: message.text)
            } else if let record = message.edit, record.decision == .discarded, record.proposal.snapshot.isLocalFiles {
                Text("Discarded \(record.proposal.path)").font(.footnote).foregroundStyle(.secondary)
            } else if let record = message.edit, let viewer = record.viewer {
                resultCard(record, viewer: viewer)
            } else if let video = message.video {
                ShortVideoCard(name: video, caption: message.text) { openVideo = chat.shortVideoDraft(for: video) }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    activityRow(message)
                    if !Self.isFailedToolNote(message.note), let look = workLook(for: message) {
                        let building = chat.running && (message.note == "Executing…" || message.edit?.decision == .pending)
                        let card = WorkPreviewCard(
                            title: AppText.local(building ? look.buildingTitle : look.doneTitle),
                            footer: AppText.local(look.footer),
                            symbol: look.symbol,
                            kind: look.kind,
                            progress: building ? nil : 1
                        )
                        if let record = message.edit, !chat.running {
                            Button { reviewingEditID = record.id } label: { card }
                                .buttonStyle(.plain)
                        } else {
                            card
                        }
                    }
                    if let record = message.edit {
                        Button(record.decision == .pending ? "Review change" : "View change") {
                            reviewingEditID = record.id
                        }
                        .disabled(chat.running)
                        .accessibilityIdentifier("reviewFileEdit")
                    }
                }
            }
        } else if message.role == "user" {
            // What the user wrote: a compact bubble on the right.
            VStack(alignment: .trailing, spacing: 6) {
                if let attachments = message.attachments, !attachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(attachments) { attachment in
                                attachmentChip(attachment)
                            }
                        }
                    }
                }
                if !message.text.isEmpty {
                    Text(message.text).textSelection(.enabled)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(KeelStyle.bubble, in: RoundedRectangle(cornerRadius: KeelStyle.bubbleRadius, style: .continuous))
                }
                if let note = message.note {
                    Text(AppText.local(note)).font(.caption).foregroundStyle(.secondary)
                }
                if message.waiting == true {
                    Label("Keel answers this as soon as a model is ready.", systemImage: "clock")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("waitingForModel")
                }
                if message.id == chat.editableMessageID, editingMessageID == nil {
                    Button { startEditing(message) } label: {
                        Image(systemName: "pencil").font(.footnote.weight(.medium))
                            .frame(width: 44, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Edit message")
                    .accessibilityIdentifier("editMessageButton")
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 44)
            .accessibilityElement(children: .contain)
        } else if message.text.isEmpty, message.resume != nil, chat.messages.last?.edit?.unfinished == true {
            // The draft card below says it: writing stopped part-way.
            EmptyView()
        } else {
            let responding = message.note == "Responding"
            VStack(alignment: .leading, spacing: 10) {
                if !responding, let thought = message.thought, !thought.isEmpty {
                    ThoughtDisclosureView(thought: thought)
                }
                if message.text.isEmpty {
                    HStack(spacing: 8) {
                        KeelMark().frame(width: 20, height: 20)
                        Text(AppText.local(responding && chat.running ? (chat.phase.isEmpty ? "Thinking…" : chat.phase) : "No reply generated."))
                            .foregroundStyle(.secondary)
                    }
                } else if let card = message.visualCard, card.isRenderable {
                    LiveVisualCardView(card: card, isPreview: false)
                } else {
                    // While a step is still being written, a tool call it starts is not shown as text.
                    ChatMessageContent(text: responding ? StepNote.narration(message.text) : message.text)
                        .equatable()
                }
                if let id = message.roomPlanID,
                   let scan = chat.messages.lazy.compactMap({ $0.attachments?.first { $0.id == id } }).first {
                    Button { openRoom = scan } label: {
                        Label("Open floor plan", systemImage: "square.grid.2x2")
                    }.buttonStyle(.borderedProminent).accessibilityIdentifier("openMeasuredPlan")
                }
                if let note = message.note, !responding, !message.text.isEmpty {
                    Text(AppText.local(note)).font(.caption).foregroundStyle(.secondary)
                }
                if !responding, !message.text.isEmpty {
                    replyActions(for: message)
                }
            }
        }
    }

    /// Copy and Listen under a finished reply.
    private func replyActions(for message: ChatMessage) -> some View {
        HStack(spacing: 4) {
            let copied = copiedMessageID == message.id
            Button {
                // Pasteboard sync can block for seconds on slow hosts;
                // the chat must never wait on it.
                let text = message.text
                Task.detached(priority: .userInitiated) { UIPasteboard.general.string = text }
                copiedMessageID = message.id
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    if copiedMessageID == message.id { copiedMessageID = nil }
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(copied ? "Reply copied" : "Copy reply")
            .accessibilityIdentifier("copyReplyButton")
            if !SpeechText.spoken(from: message.text).isEmpty {
                let speaking = speech.speakingMessageID == message.id
                Button {
                    speech.toggle(messageID: message.id, text: message.text)
                } label: {
                    Image(systemName: speaking ? "stop.circle.fill" : "speaker.wave.2")
                        .foregroundStyle(speaking ? KeelStyle.detail : Color.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(speaking ? "Stop reading reply" : "Read reply aloud")
                .accessibilityIdentifier("speakReplyButton")
            }
            ShareLink(item: message.text) {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Share reply")
            .accessibilityIdentifier("shareReplyButton")
            if message.id == chat.retryableReplyID, models.installed.contains(models.selected) {
                Button {
                    if chat.redoDropsResults { confirmingRetry = true } else { retryReply() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Try again")
                .accessibilityIdentifier("retryReplyButton")
                .confirmationDialog("Try again?", isPresented: $confirmingRetry, titleVisibility: .visible) {
                    Button("Try again", role: .destructive) { retryReply() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("What Keel made in this reply and you have not saved is removed from the chat.")
                }
            }
            Spacer(minLength: 0)
        }
        .font(.footnote.weight(.medium))
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private func retryReply() {
        speech.stop()
        followingReply = true
        cancelEditing()
        chat.retryReply(model: models.current, path: models.path(models.current))
    }

    /// Puts a sent message back in the message box. Nothing changes in the
    /// chat until the new version is sent.
    private func startEditing(_ message: ChatMessage) {
        draftBeforeEdit = draft
        chat.discardPendingMedia(pendingAttachments)
        draft = message.text
        pendingAttachments = message.attachments ?? []
        editingMessageID = message.id
        composing = true
    }

    private func cancelEditing() {
        guard editingMessageID != nil else { return }
        editingMessageID = nil
        draft = draftBeforeEdit
        // Files added while editing go; the message keeps its own.
        chat.discardPendingMedia(pendingAttachments)
        pendingAttachments = []
    }

    private var editingBanner: some View {
        HStack(spacing: 8) {
            Label("Editing your message. Sending replaces its reply.", systemImage: "pencil")
                .font(.footnote).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button { cancelEditing() } label: { Image(systemName: "xmark").frame(width: 44, height: 32).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel("Cancel editing")
                .accessibilityIdentifier("cancelEditButton")
        }
        .padding(.leading, 10)
    }

    private var publishBanner: some View {
        Button { showingPublish = true } label: {
            HStack(spacing: 8) {
                Image(systemName: chat.publishState == nil ? "arrow.up.circle" : "arrow.up.right.square")
                    .foregroundStyle(KeelStyle.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(chat.publishState?.statusText ?? "Publish reviewed changes")
                        .font(.caption.weight(.medium)).foregroundStyle(.primary)
                    if chat.publishIsStale {
                        Text("Changes changed since this publish")
                            .font(.caption2).foregroundStyle(.orange)
                    } else if chat.publishState == nil {
                        Text("Push a branch and run the exact CI gate")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Text("Publish").font(.caption.weight(.semibold)).foregroundStyle(KeelStyle.accent)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(KeelStyle.accent.opacity(0.35)))
            .padding(.horizontal).padding(.bottom, 6)
        }
        .buttonStyle(.plain)
        .disabled(chat.running)
        .accessibilityIdentifier("openPublish")
    }

    /// A suggestion on the empty chat: tapping it starts the message.
    private struct Starter {
        let text: String
        let symbol: String
        var prompt: String? = nil
        var opensFiles = false
        static let general = [
            Starter(text: "Draft a message", symbol: "pencil.line",
                    prompt: "Write a short, friendly text saying I'll be 10 minutes late."),
            Starter(text: "Explain an idea", symbol: "lightbulb",
                    prompt: "Explain why leaves change colour in autumn in two short sentences."),
            Starter(text: "Plan a trip", symbol: "checklist",
                    prompt: "Give me a short packing list for a weekend trip."),
            Starter(text: "Add a file", symbol: "doc.text", opensFiles: true)
        ]
    }

    private var welcome: some View {
        let compact = verticalSizeClass == .compact
        let app = chat.repository == nil ? chat.activeApp : nil
        return VStack(alignment: .leading, spacing: compact ? 12 : 20) {
            if compact {
                HStack(spacing: 8) {
                    KeelMark().frame(width: 30, height: 30).accessibilityHidden(true)
                    Text(AppText.local(app?.summary ?? "How can I help?"))
                        .font(.title3.weight(.medium))
                }
            } else {
                KeelMark().frame(width: 48, height: 48).padding(.leading, -8)
                VStack(alignment: .leading, spacing: 10) {
                    if let app {
                        Text(AppText.local(app.title).uppercased()).font(.caption2.weight(.semibold))
                            .tracking(2).foregroundStyle(KeelStyle.accent)
                    }
                    Text(AppText.local(app?.summary ?? "How can I help?"))
                        .font(.system(.largeTitle, design: .rounded).weight(.medium)).tracking(-0.8)
                }
            }
            if !models.installed.contains(models.selected) {
                modelSetup
                if app == nil, chat.repository == nil, pendingAttachments.isEmpty {
                    Button("Try a calculation") {
                        draft = String(localized: "What is 17 × 23?")
                        composing = true
                    }
                    .accessibilityIdentifier("tryCalculation")
                    starterGrid(for: nil)
                }
            } else {
                starterGrid(for: app)
                if models.current.isSystem && !models.hasDownloadedChatModel {
                    HStack(spacing: 12) {
                        Text("Using Apple’s built-in model. More models are available for longer chats and files.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Button("Models", action: chooseModel)
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("upgradeFromSystemModel")
                    }
                    .padding(12)
                    .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: KeelStyle.cardRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: KeelStyle.cardRadius, style: .continuous).strokeBorder(KeelStyle.hairline))
                }
            }
            if chat.repository != nil {
                Label("Keel can read this project and propose edits. Review each change before applying it. Publishing is a separate step.", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.padding(.vertical, compact ? 0 : 24).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Suggestions on the empty chat. The general ones are whole questions, so
    /// one tap sends them; an app's are openings the user finishes.
    private func starterGrid(for app: AppPreset?) -> some View {
        let starters = app.map { app in app.starters.map { Starter(text: $0, symbol: app.symbol) } } ?? Starter.general
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(starters, id: \.text) { starter in
                Button {
                    if starter.opensFiles {
                        composing = false
                        showingFileImporter = true
                    } else if let prompt = starter.prompt {
                        sendMessage(AppText.local(prompt), attachments: [])
                    } else {
                        draft = AppText.local(starter.text)
                        composing = true
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: starter.symbol).font(.title3).foregroundStyle(KeelStyle.accent)
                        Text(AppText.local(starter.text)).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(14).frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                    .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: KeelStyle.cardRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: KeelStyle.cardRadius, style: .continuous).strokeBorder(KeelStyle.hairline))
                }.buttonStyle(.plain)
            }
        }
    }

    private func smallerInstalledModel(than previousModelID: String) -> LocalModel? {
        let previousBytes = models.catalog.first { $0.id == previousModelID }?.bytes ?? Int64.max
        let candidates = models.catalog.filter {
            $0.id != previousModelID && models.installed.contains($0.id) && $0.bytes < previousBytes
        }
        return candidates.max(by: { $0.bytes < $1.bytes })
    }

    private func memoryRecovery(previousModel: String) -> some View {
        let smaller = smallerInstalledModel(than: previousModel)
        return VStack(alignment: .leading, spacing: 8) {
            Label("This model ran out of memory. Your message is saved.", systemImage: "exclamationmark.circle")
                .font(.footnote).foregroundStyle(.secondary)
            if models.selected == previousModel || !models.installed.contains(models.selected) {
                if let smaller {
                    HStack(spacing: 8) {
                        Button("Retry with \(smaller.name)") {
                            models.selected = smaller.id
                            chat.continueReply(model: smaller, path: models.path(smaller))
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("continueReplyButton")
                        Button("Choose another model", action: chooseModel)
                            .buttonStyle(.bordered)
                    }
                } else {
                    Button("Choose another model", action: chooseModel)
                        .buttonStyle(.borderedProminent)
                }
            } else {
                Button("Retry with \(models.current.name)") {
                    chat.continueReply(model: models.current, path: models.path(models.current))
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("continueReplyButton")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal).padding(.bottom, 12)
    }

    private var modelSetup: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let id = models.downloading, let model = models.catalog.first(where: { $0.id == id }) {
                Text(models.verifying ? "Checking the download…" : "Downloading \(model.name)…")
                    .font(.subheadline.weight(.medium))
                ProgressView(value: models.progress)
                    .accessibilityLabel("Download progress")
                Text(chat.waitingForModel
                     ? "Keep Keel open. Your question is answered when the download is ready."
                     : "Keep Keel open. Ask your first question now, and Keel answers it when the download is ready.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Pause download") { models.cancel() }
            } else if let ready = models.catalog.first(where: { models.installed.contains($0.id) }) {
                if ready.isSystem {
                    Text("Apple’s built-in model is ready. You can chat offline.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Button {
                    models.selected = ready.id
                    Task { await chat.unloadModelsNow() }
                } label: {
                    Text(ready.isSystem ? "Start chatting" : "Use \(ready.name)")
                        .foregroundStyle(KeelStyle.background)
                }
                .buttonStyle(.borderedProminent)
                .disabled(models.isTransferring)
            } else if let model = hardware.setupModel(for: models) {
                if let error = models.error {
                    Text(AppText.local(error)).font(.footnote).foregroundStyle(.secondary)
                }
                let size = ByteCountFormatter.string(fromByteCount: model.downloadBytes, countStyle: .file)
                Text("Download \(model.name) once (\(size)), then chat offline.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if verticalSizeClass != .compact, !chat.waitingForModel {
                    Text("You can ask your first question now. Keel answers it when the download is ready.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    models.install(model)
                } label: {
                    Text(models.partialBytes[model.id] == nil ? "Download and get started" : "Resume download")
                        .foregroundStyle(KeelStyle.background)
                }
                .buttonStyle(.borderedProminent)
                .disabled(models.isTransferring)
                .accessibilityIdentifier("downloadRecommendedModel")
            } else {
                Text("Keel couldn't find a built-in download that fits this device.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Button("Browse models", action: chooseModel)
                .accessibilityIdentifier("setupLocalModel")
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            let capBadge = chat.contextWindowCap.activeBadge(forModelDefault: models.current.contextSize)
            let thinking = chat.thinkingEnabled && models.current.family.supportsThinking
            if thinking || capBadge != nil {
                HStack(spacing: 6) {
                    if thinking {
                        Button {
                            _ = chat.setThinkingEnabled(false)
                        } label: {
                            Label("Thinking on", systemImage: "brain.head.profile.fill")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(KeelStyle.accent.opacity(0.16), in: Capsule())
                                .foregroundStyle(KeelStyle.accent)
                        }
                        .buttonStyle(.plain)
                        .disabled(chat.running)
                        .accessibilityLabel("Thinking on. Tap to turn off.")
                        .accessibilityIdentifier("thinkingActivePill")
                    }
                    if let capBadge {
                        Text(capBadge)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(KeelStyle.surface, in: Capsule())
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("contextCapActiveBadge")
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
            }
            if editingMessageID != nil { editingBanner }
            if let url = chat.sharedSocialVideoURL, !pendingAttachments.contains(where: { $0.source == .video }) {
                socialVideoNotice(url)
            }
            if chat.canSwitchMode && chat.chatMode == .chat && !chat.running {
                Button { _ = chat.setChatMode(.work) } label: {
                    if ConversationRow.suggestsCreation(draft) {
                        Label("Enable file creation for this chat", systemImage: "doc.badge.plus")
                    } else {
                        Label("Quick replies · Switch to Work", systemImage: "bubble.left")
                    }
                }.font(.footnote).padding(.horizontal, 10).frame(minHeight: 44).accessibilityIdentifier("enableCreation")
            }
            DictationDoubtsRow(draft: $draft, doubts: $dictation.doubts) { composing = true }
            if !pendingAttachments.isEmpty || isProcessingAttachment {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(pendingAttachments) { attachment in
                            attachmentChip(attachment) {
                                chat.discardPendingMedia([attachment])
                                pendingAttachments.removeAll { $0.id == attachment.id }
                            }
                        }
                        if isProcessingAttachment {
                            AttachmentLoadingChipView(title: processingStatusText) {
                                processingTask?.cancel()
                                #if canImport(PhotosUI)
                                selectedPhotoItem = nil
                                #endif
                                isProcessingAttachment = false
                                processingStatusText = ""
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier("pendingAttachmentsTray")
            }

            HStack(alignment: .bottom, spacing: 6) {
                Menu {
                    if chat.canSwitchMode {
                        Menu {
                            Button { _ = chat.setChatMode(.work) } label: {
                                Label("Work · Answers and creations", systemImage: chat.chatMode == .work ? "checkmark" : "sparkles")
                            }.accessibilityIdentifier("mode-work")
                            Button { _ = chat.setChatMode(.chat) } label: {
                                Label("Quick replies · No file edits", systemImage: chat.chatMode == .chat ? "checkmark" : "bubble.left")
                            }.accessibilityIdentifier("mode-chat")
                        } label: {
                            Label(chat.chatMode == .chat ? "Quick replies" : "Work mode", systemImage: "slider.horizontal.3")
                        }.accessibilityIdentifier("modePicker")
                    }
                    Button { showingSchedule = true } label: {
                        Label("Schedule task", systemImage: "clock")
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingAttachments.isEmpty)
                    .accessibilityIdentifier("scheduleTaskMenuOption")
                    Button {
                        _ = chat.setThinkingEnabled(!chat.thinkingEnabled)
                    } label: {
                        Label(chat.thinkingEnabled ? "Thinking on" : "Thinking off",
                              systemImage: chat.thinkingEnabled ? "brain.head.profile.fill" : "brain.head.profile")
                    }
                    .disabled(!models.current.family.supportsThinking)
                    .accessibilityIdentifier("thinkingToggleMenuOption")
                    Button {
                        showingFileImporter = true
                    } label: {
                        Label("File or recording", systemImage: "doc")
                    }
                    .accessibilityIdentifier("attachFileMenuOption")
                    Button { composing = false; voiceOn = true } label: {
                        Label("Talk with Keel", systemImage: "waveform")
                    }
                    .disabled(!models.installed.contains(models.selected) || !pendingAttachments.isEmpty)
                    .accessibilityIdentifier("voiceConversationMenuOption")
                    if CameraCapture.isAvailable {
                        Button { showingCamera = true } label: {
                            Label(models.current.visionFile == nil ? "Take photo as text" : "Take photo", systemImage: "camera")
                        }
                        .accessibilityIdentifier("takePhotoMenuOption")
                    }
                    if Release12Features.roomPlanAnd3D && chat.repository == nil && RoomScanView.supported {
                        Button { roomTask = chat.activeTaskID } label: {
                            Label("Scan room", systemImage: "viewfinder")
                        }.accessibilityIdentifier("scanRoom")
                    }
                    if DocumentScanner.isAvailable {
                        Button { showingScanner = true } label: {
                            Label("Scan document", systemImage: "doc.viewfinder")
                        }
                        .accessibilityIdentifier("scanDocumentMenuOption")
                    }

                    #if canImport(PhotosUI)
                    let photoLabel = "Photo or video"
                    Button { showingPhotoPicker = true } label: {
                        Label(AppText.local(photoLabel), systemImage: "camera.viewfinder")
                    }
                    .accessibilityIdentifier("photoAsTextMenuOption")
                    #endif
                } label: {
                    Image(systemName: "plus").fontWeight(.semibold).frame(width: 40, height: 40)
                }
                .disabled(chat.running || isProcessingAttachment)
                .accessibilityLabel("Add to chat")
                .accessibilityIdentifier("composerAddMenu")

                TextField(pendingAttachments.isEmpty ? "Ask anything" : "Ask about attachments…", text: $draft, axis: .vertical)
                    .lineLimit(1...6).focused($composing).padding(.vertical, 9).accessibilityIdentifier("localChatInput")

                if !chat.running, !isProcessingAttachment {
                    Button { toggleDictation() } label: {
                        Image(systemName: dictation.active ? "mic.fill" : "mic").font(.body.weight(.medium))
                            .foregroundStyle(dictation.active ? KeelStyle.background : KeelStyle.accent)
                            .frame(width: 44, height: 44)
                            .background(dictation.active ? KeelStyle.accent : Color.clear, in: Circle())
                            .symbolEffect(.pulse, isActive: dictation.recording)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dictation.active ? "Stop dictation" : "Dictate")
                    .accessibilityHint(dictation.active ? "" : "Your words appear in the message box. Speech stays on this \(KeelDevice.name).")
                    .accessibilityIdentifier("dictateButton")
                }
                if chat.running {
                    Button { chat.stop() } label: {
                        Image(systemName: "stop.fill").font(.caption2.weight(.black)).frame(width: 40, height: 40)
                            .foregroundStyle(KeelStyle.background)
                            .background(KeelStyle.accent, in: Circle())
                    }
                    .accessibilityLabel("Stop reply")
                } else {
                    Button {
                        dictation.stop()
                        dictation.doubts = []
                        let attachments = pendingAttachments
                        let wordless = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        let text = wordless && attachments.contains(where: { $0.source == .video }) ? ClipAttachment.reactionPrompt
                            : wordless && attachments.contains(where: { $0.source == .audio }) ? Transcript.summaryPrompt : draft
                        sendMessage(text, attachments: attachments)
                    } label: {
                        Image(systemName: "arrow.up").fontWeight(.bold).frame(width: 40, height: 40)
                            .foregroundStyle(canSend ? KeelStyle.background : Color.secondary)
                            .background(canSend ? KeelStyle.accent : Color.secondary.opacity(0.15), in: Circle())
                    }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Send message")
                        .disabled(!canSend)
                        .accessibilityIdentifier("sendMessageButton")
                }
            }
        }.padding(8).background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(KeelStyle.hairline))
            .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
            .overlay(alignment: .top) {
                if !chat.running && chat.chatMode == .work && !chat.thinkingEnabled
                    && chat.contextWindowCap.activeBadge(forModelDefault: models.current.contextSize) == nil
                    && pendingAttachments.isEmpty && !isProcessingAttachment && chat.sharedSocialVideoURL == nil
                    && !livePreviewActive {
                    Text("On this \(KeelDevice.name)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(KeelStyle.background, in: Capsule())
                        // Centred on the box's top edge at any text size; capped so
                        // the largest sizes cannot grow it over the message field.
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .accessibilityIdentifier("onThisiPhone")
                        // No height of its own, so its middle sits on the edge. An
                        // alignment guide here was ignored and it hung inside the box.
                        .fixedSize().frame(height: 0)
                }
            }
            .padding(.horizontal).padding(.top, 14).padding(.bottom, 12)
            .background(KeelStyle.background)
            .sensoryFeedback(.impact(weight: .light), trigger: chat.running) { _, running in running }
            .sensoryFeedback(.success, trigger: chat.running) { was, running in was && !running }
    }

    private func attachmentChip(_ attachment: Attachment, onRemove: (() -> Void)? = nil) -> some View {
        let room = RoomMeasurements.read(attachment) != nil
        let open: (() -> Void)?
        if room { open = { openRoom = attachment } }
        else if attachment.source == .video { open = { playingClip = attachment } }
        else { open = nil }
        return AttachmentChipView(attachment: attachment, isRoom: room, onOpen: open, onRemove: onRemove)
    }

    private func socialVideoNotice(_ url: URL) -> some View {
        let isTikTok = url.host?.lowercased().hasSuffix("tiktok.com") == true
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Link(isTikTok ? "TikTok link" : "Instagram Reel", destination: url)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button { chat.sharedSocialVideoURL = nil } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Dismiss video link")
            }
            Text("Only the link came through. Save the clip or make a screen recording, then add it from Photos.")
                .font(.caption)
                .foregroundStyle(.secondary)
            #if canImport(PhotosUI)
            Button("Add clip") { showingPhotoPicker = true }
                .font(.subheadline.weight(.medium))
                .disabled(isProcessingAttachment || chat.running)
                .accessibilityIdentifier("addSharedClip")
            #endif
        }
        .padding(8)
    }

    private func toggleDictation() {
        if dictation.finishing { dictation.stop(); return }
        if dictation.active { dictation.finish(); return }
        speech.stop()
        dictation.checksWords = true
        dictationBase = draft
        Task { await dictation.start() }
    }

    private var livePreviewEnabled: Bool {
        !chat.running && !voiceOn && verticalSizeClass != .compact
            && chat.repository == nil && chat.activeApp == nil && chat.activeProject == nil
            && pendingAttachments.isEmpty && !isProcessingAttachment
    }

    /// Sends to the chosen model, or leaves the question waiting in the chat
    /// when no model is ready yet.
    private func sendMessage(_ text: String, attachments: [Attachment]) {
        let model = models.current, path = models.path(models.current)
        let ready = models.installed.contains(models.selected)
        let sent = editingMessageID.map { chat.resend($0, text: text, attachments: attachments, model: model, path: path, ready: ready) }
            ?? chat.send(text, attachments: attachments, model: model, path: path, ready: ready)
        guard sent else { return }
        editingMessageID = nil
        followingReply = true
        draft = ""
        livePreviewActive = false
        chat.sharedSocialVideoURL = nil
        pendingAttachments = []
        composing = false
        reviewingEditID = nil
    }

    private var canSend: Bool {
        !(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pendingAttachments.isEmpty)
            && !isProcessingAttachment && (!chat.waitingForModel || editingMessageID != nil)
    }

    private func handleImportedFile(_ url: URL, removeAfterImport: Bool = false) {
        let taskID = chat.activeTaskID
        let hasVision = models.current.visionFile != nil
        isProcessingAttachment = true
        processingStatusText = SharedInbox.isMovieFilename(url.lastPathComponent) ? "Reading clip…"
            : Transcript.isAudioFilename(url.lastPathComponent) ? "Transcribing…" : "Reading file…"
        processingTask?.cancel()
        processingTask = Task {
            defer { if removeAfterImport { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
            do {
                let attachment = try await ImportedFileAttachment.load(
                    from: url,
                    hasVision: hasVision,
                    speech: RecordingReader(),
                    onOCRStart: {
                        Task { @MainActor in
                            if chat.activeTaskID == taskID { processingStatusText = "Recognizing text…" }
                        }
                    },
                    onTranscribing: { done in
                        Task { @MainActor in
                            if chat.activeTaskID == taskID, isProcessingAttachment {
                                processingStatusText = "Transcribing… \(Int(done * 100))%"
                            }
                        }
                    }
                )
                guard !Task.isCancelled, chat.activeTaskID == taskID else {
                    chat.discardPendingMedia([attachment])
                    return
                }
                pendingAttachments.append(attachment)
                isProcessingAttachment = false
                processingStatusText = ""
            } catch is CancellationError {
                guard !Task.isCancelled, chat.activeTaskID == taskID else { return }
                isProcessingAttachment = false
                processingStatusText = ""
            } catch {
                guard !Task.isCancelled, chat.activeTaskID == taskID else { return }
                chat.error = error.localizedDescription
                isProcessingAttachment = false
                processingStatusText = ""
            }
        }
    }

    /// A photo just taken with the camera: attached as an image when the
    /// model can see, otherwise read for its text, like a photo from the library.
    /// Scanned pages become one text attachment, read on the phone page by page.
    private func handleScannedPages(_ pages: [Data]) {
        let taskID = chat.activeTaskID
        isProcessingAttachment = true
        processingStatusText = pages.count == 1 ? "Reading the page…" : String(localized: "Reading \(pages.count) pages…")
        processingTask = Task {
            do {
                #if canImport(Vision)
                let recognizer: any TextRecognizer = VisionTextRecognizer()
                #else
                let recognizer: any TextRecognizer = MockTextRecognizer()
                #endif
                var texts: [String] = []
                for page in pages {
                    try Task.checkCancellation()
                    texts.append(try await recognizer.recognizeText(from: page))
                }
                guard !Task.isCancelled, chat.activeTaskID == taskID else { return }
                let text = DocumentScanText.combine(texts)
                await MainActor.run {
                    pendingAttachments.append(Attachment(
                        filename: "Scan \(Date().formatted(date: .omitted, time: .shortened)).txt",
                        mimeType: "text/plain", extractedText: text, byteSize: pages.reduce(0) { $0 + $1.count }, source: .photoOCR))
                    isProcessingAttachment = false
                }
            } catch {
                guard !Task.isCancelled, chat.activeTaskID == taskID else { return }
                await MainActor.run {
                    chat.error = error.localizedDescription
                    isProcessingAttachment = false
                }
            }
        }
    }

    private func handleCapturedPhoto(_ data: Data) {
        let taskID = chat.activeTaskID
        if models.current.visionFile != nil {
            do { pendingAttachments.append(try PhotoAttachment.make(data)) }
            catch { chat.error = error.localizedDescription }
            return
        }
        isProcessingAttachment = true
        processingStatusText = "Recognizing text…"
        processingTask = Task {
            do {
                #if canImport(Vision)
                let recognizer: any TextRecognizer = VisionTextRecognizer()
                #else
                let recognizer: any TextRecognizer = MockTextRecognizer()
                #endif
                let text = try await recognizer.recognizeText(from: data)
                guard !Task.isCancelled, chat.activeTaskID == taskID else { return }
                await MainActor.run {
                    pendingAttachments.append(Attachment(
                        filename: "Photo \(Date().formatted(date: .omitted, time: .shortened)).txt",
                        mimeType: "text/plain", extractedText: text, byteSize: data.count, source: .photoOCR))
                    isProcessingAttachment = false
                }
            } catch {
                guard !Task.isCancelled, chat.activeTaskID == taskID else { return }
                await MainActor.run {
                    chat.error = error.localizedDescription
                    isProcessingAttachment = false
                }
            }
        }
    }

    #if canImport(PhotosUI)
    private func handleSelectedClip(_ item: PhotosPickerItem) {
        let taskID = chat.activeTaskID
        isProcessingAttachment = true
        processingStatusText = "Loading clip…"
        processingTask?.cancel()
        processingTask = Task {
            do {
                guard let clip = try await item.loadTransferable(type: PickedClip.self) else {
                    throw AttachmentError.extractionFailed("Keel couldn’t open the selected clip.")
                }
                guard !Task.isCancelled, chat.activeTaskID == taskID else {
                    try? FileManager.default.removeItem(at: clip.url.deletingLastPathComponent())
                    return
                }
                selectedPhotoItem = nil
                processingTask = nil
                handleImportedFile(clip.url, removeAfterImport: true)
            } catch {
                guard !Task.isCancelled, chat.activeTaskID == taskID else { return }
                if !(error is CancellationError) {
                    chat.error = error.localizedDescription
                }
                selectedPhotoItem = nil
                processingStatusText = ""
                isProcessingAttachment = false
            }
        }
    }

    private func handleSelectedPhoto(_ item: PhotosPickerItem) {
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
            handleSelectedClip(item)
            return
        }
        let taskID = chat.activeTaskID
        let usesVision = models.current.visionFile != nil
        isProcessingAttachment = true
        processingStatusText = "Reading photo…"
        processingTask = Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    await MainActor.run {
                        chat.error = "Could not load photo data."
                        isProcessingAttachment = false
                        selectedPhotoItem = nil
                    }
                    return
                }
                guard !Task.isCancelled, chat.activeTaskID == taskID else { return }
                if usesVision {
                    let photo = try PhotoAttachment.make(data)
                    pendingAttachments.append(photo)
                    isProcessingAttachment = false; selectedPhotoItem = nil
                    return
                }
                await MainActor.run {
                    processingStatusText = "Recognizing text…"
                }

                #if canImport(Vision)
                let recognizer: any TextRecognizer = VisionTextRecognizer()
                #else
                let recognizer: any TextRecognizer = MockTextRecognizer()
                #endif

                let text = try await recognizer.recognizeText(from: data)
                guard !Task.isCancelled, chat.activeTaskID == taskID else { return }

                await MainActor.run {
                    let filename = "Photo \(Date().formatted(date: .omitted, time: .shortened)).txt"
                    let attachment = Attachment(
                        filename: filename,
                        mimeType: "text/plain",
                        extractedText: text,
                        byteSize: data.count,
                        source: .photoOCR
                    )
                    pendingAttachments.append(attachment)
                    isProcessingAttachment = false
                    selectedPhotoItem = nil
                }
            } catch {
                guard !Task.isCancelled, chat.activeTaskID == taskID else { return }
                await MainActor.run {
                    chat.error = error.localizedDescription
                    isProcessingAttachment = false
                    selectedPhotoItem = nil
                }
            }
        }
    }
    #endif
}

func repositoryActivityText(_ text: String) -> String {
    let clean = RepeatGuard.stripInternalNotes(text)
    let source = clean.isEmpty ? text : clean
    guard let value = try? JSONSerialization.jsonObject(with: Data(source.utf8)) as? [String: Any] else { return source }
    if let content = value["content"] as? String, let start = value["start_line"] as? Int {
        return content.components(separatedBy: "\n").enumerated().map { "\(start + $0.offset)  \($0.element)" }.joined(separator: "\n")
    }
    if let entries = value["entries"] as? [String] {
        let next = (value["next_offset"] as? Int).map { "\nMore from offset \($0)." } ?? ""
        return (entries.isEmpty ? "Empty directory" : entries.joined(separator: "\n")) + next
    }
    if let entries = value["entries"] as? [[String: String]] {
        let names = entries.map { ($0["name"] ?? "") + ($0["kind"] == "directory" ? "/" : "") }.joined(separator: "\n")
        return names.isEmpty ? "Empty directory" : names
    }
    if value["result_type"] as? String == "repository_search", let matches = value["matches"] as? [String] {
        let scope = (value["path"] as? String).map { "\($0) · " } ?? ""
        let query = value["query"] as? String ?? ""
        var parts = ["\(scope)search: \(query)"]
        parts.append(matches.isEmpty ? (value["note"] as? String ?? "No matches.") : matches.joined(separator: "\n"))
        if let related = value["related"] as? [String], !related.isEmpty {
            parts.append("Related:\n" + related.joined(separator: "\n"))
        }
        if let named = value["files_named_like_query"] as? [String], !named.isEmpty {
            parts.append("Matching filenames:\n" + named.joined(separator: "\n"))
        }
        if let pending = value["files_not_searched"] as? Int, pending > 0 {
            parts.append("\(pending) file(s) could not be searched.")
        }
        if let next = value["next_offset"] as? Int {
            parts.append("More matches from offset \(next).")
        }
        return parts.joined(separator: "\n\n")
    }
    if value["result_type"] as? String == "file_search", let matches = value["matches"] as? [[String: Any]] {
        let lines = matches.map { "\($0["line"] as? Int ?? 0)  \($0["content"] as? String ?? "")" }.joined(separator: "\n")
        let scope = "\(value["path"] as? String ?? "File") · literal search from line \(value["search_start_line"] as? Int ?? 1)"
        let continuation = (value["next_start_line"] as? Int).map { "\nMore matches from line \($0)." } ?? ""
        return scope + "\n\n" + (lines.isEmpty ? "No matching lines in this file range." : lines) + continuation
    }
    return text
}

struct ModelLibraryView: View {
    @EnvironmentObject private var models: ModelLibrary
    @EnvironmentObject private var images: ImageModelStore
    @EnvironmentObject private var narration: NarrationVoiceStore
    @EnvironmentObject private var chat: LocalChat
    @EnvironmentObject private var hardware: HardwareRecommendationStore
    @EnvironmentObject private var computer: ComputerHostStore
    var openComputer: (() -> Void)? = nil
    @AppStorage(RuntimeRouter.useMLXKey) private var useMLXInChats = false
    @State private var removal: String?
    @State private var discardPartial = false
    @State private var choosingFile = false
    @State private var link = ""
    @State private var choosingVoiceFile = false
    @State private var voiceLink = ""
    @State private var choosingImagePack = false
    @State private var imagePackLink = ""
    @Environment(\.dismiss) private var dismiss

    private var kokoroVoiceContentTypes: [UTType] {
        [
            .json,
            UTType(filenameExtension: "bin", conformingTo: .data) ?? .data,
            UTType(filenameExtension: "npy", conformingTo: .data) ?? .data,
        ]
    }

    private var catalogByID: [String: LocalModel] {
        Dictionary(uniqueKeysWithValues: models.catalog.map { ($0.id, $0) })
    }

    var body: some View {
        let recommendations = hardware.recommendations(for: models, mode: models.mode, usesMLXForLFM3: useMLXInChats)
        let hasReadyModel = models.catalog.contains { models.installed.contains($0.id) }
        let starterID = hasReadyModel ? nil : hardware.setupModel(for: models)?.id
        let starter = recommendations.first { $0.id == starterID && $0.fits }
        let fitting = [starter].compactMap { $0 }
            + recommendations.filter { $0.fits && $0.id != starter?.id }
        let tooLarge = recommendations.filter { !$0.fits }
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        KeelMark().frame(width: 40, height: 40)
                        Text("Your models. Your \(KeelDevice.name).").font(.title2.weight(.semibold))
                    }
                    Text("Download a model, then chat without a connection. Models run here and never send your prompts to a server.")
                        .foregroundStyle(.secondary)
                }.listRowBackground(KeelStyle.surface)
                if computer.isPaired, let openComputer {
                    Section("My Computer") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(computer.displayName, systemImage: "desktopcomputer").font(.headline)
                                Spacer()
                                Text(computer.online ? "Online" : "Offline")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(computer.online ? KeelStyle.accent : .secondary)
                            }
                            Text("\(computer.modelLabel) · Runs in the background while this \(KeelDevice.name) stays free for local chats.")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("Open computer chat") {
                                dismiss()
                                openComputer()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .accessibilityIdentifier("openComputerFromModels")
                        }
                        .padding(.vertical, 4)
                    }.listRowBackground(KeelStyle.surface)
                }
                ForEach(fitting) { rec in
                    if let model = catalogByID[rec.id] {
                        Section {
                            modelCard(model, recommendation: rec, featured: rec.id == fitting.first?.id)
                        }.listRowBackground(KeelStyle.surface)
                    }
                }
                if !tooLarge.isEmpty {
                    Section("Needs more memory") {
                        ForEach(tooLarge) { rec in
                            if let model = catalogByID[rec.id] {
                                modelCard(model, recommendation: rec, featured: false)
                            }
                        }
                    }.listRowBackground(KeelStyle.surface)
                }
                Section("Images") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Fast · \(ImageModelStore.pack.name)").font(.headline)
                            Spacer()
                            if images.builtInInstalled && !images.canUpgrade {
                                Image(systemName: images.activePack?.id == ImageModelStore.pack.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(images.activePack?.id == ImageModelStore.pack.id ? KeelStyle.accent : .secondary)
                            }
                        }
                        Text("Makes pictures on this \(KeelDevice.name) in the Images tab and Work chats. 8-step Core ML model (FP16 text encoder & VAE, 6-bit Neural Engine U-Net). The chat model steps aside while it draws.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text("\(ByteCountFormatter.string(fromByteCount: ImageModelStore.pack.totalBytes, countStyle: .file)) · On-device · Core ML")
                            .font(.caption).foregroundStyle(.secondary)
                        if let reason = ImageModelStore.unsupportedReason {
                            Text(reason).font(.caption).foregroundStyle(.orange)
                        } else if images.importing == nil, let progress = images.progress {
                            ProgressView(value: progress)
                            HStack {
                                Text("Downloading \(Int(progress * 100))%").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Pause") { images.pause() }
                            }
                        } else if images.canUpgrade {
                            Text("Stable Diffusion 2.1 is currently installed. Upgrading replaces it with \(ImageModelStore.pack.name) for faster, sharper results.")
                                .font(.caption).foregroundStyle(.secondary)
                            HStack(spacing: 16) {
                                Button("Upgrade image model") { images.download() }
                                    .disabled(chat.running || models.isTransferring || images.downloading)
                                    .accessibilityIdentifier("downloadImageModel")
                                Button("Remove", role: .destructive) { images.remove() }
                                    .disabled(chat.running || images.downloading)
                            }
                        } else if images.builtInInstalled {
                            HStack(spacing: 16) {
                                if images.activePack?.id != ImageModelStore.pack.id {
                                    Button("Use") { images.selectPack(ImageModelStore.pack.id) }
                                        .disabled(chat.running || images.downloading)
                                }
                                Button("Remove", role: .destructive) { images.remove() }
                                    .disabled(chat.running || images.downloading)
                            }
                        } else {
                            Button("Download image model") { images.download() }
                                .disabled(chat.running || models.isTransferring || images.downloading)
                                .accessibilityIdentifier("downloadImageModel")
                        }
                    }.padding(.vertical, 8).buttonStyle(.borderless)
                    if Release12Features.imagePresets {
                        ImagePresetChoices(images: images, busy: chat.running || models.isTransferring)
                    }
                    ForEach(images.importedPacks) { pack in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(pack.asImageModelPack().name).font(.headline)
                                Spacer()
                                if images.activePack?.id == pack.id {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(KeelStyle.accent)
                                }
                            }
                            Text(ByteCountFormatter.string(fromByteCount: pack.bytes, countStyle: .file) + " · " + pack.engineSummary + " · " + pack.sourceLabel)
                                .font(.caption).foregroundStyle(.secondary)
                            HStack(spacing: 16) {
                                if images.activePack?.id != pack.id {
                                    Button("Use") { images.selectPack(pack.id) }
                                        .disabled(chat.running || images.downloading)
                                }
                                Menu {
                                    Button {
                                        images.setImportedEngine(pack.id, engine: .lcm)
                                    } label: {
                                        Label("LCM · 8 steps", systemImage: pack.engine == .lcm ? "checkmark" : "bolt")
                                    }
                                    Button {
                                        images.setImportedEngine(pack.id, engine: .standard)
                                    } label: {
                                        Label("Standard · 20 steps", systemImage: pack.engine == .standard ? "checkmark" : "slider.horizontal.3")
                                    }
                                } label: {
                                    Text(pack.engine == .lcm ? "LCM (8 steps)" : "Standard (20 steps)")
                                        .font(.caption.weight(.medium))
                                }
                                .disabled(chat.running || images.downloading)
                                Spacer()
                                Button("Remove", role: .destructive) { images.removeImported(pack.id) }
                                    .disabled(chat.running || images.downloading)
                            }
                        }.padding(.vertical, 6).buttonStyle(.borderless)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Bring your own Core ML image pack: import a compiled Stable Diffusion 1.x, 2.x or LCM pack (.zip or folder from Files, or a public Hugging Face link).")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let status = images.importing {
                            if let progress = images.progress { ProgressView(value: progress) }
                            HStack {
                                Text(status).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Cancel") { images.pause() }
                            }
                        } else {
                            Button { choosingImagePack = true } label: {
                                Label("Import Core ML pack (.zip or folder)", systemImage: "square.and.arrow.down")
                            }
                            .disabled(chat.running || models.isTransferring || images.downloading)
                            .accessibilityIdentifier("importImagePackFile")
                            HStack {
                                TextField("Or paste a Hugging Face Core ML link", text: $imagePackLink)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                                    .accessibilityIdentifier("imagePackLink")
                                Button("Add") {
                                    images.importPack(link: imagePackLink)
                                    if images.importing != nil { imagePackLink = "" }
                                }
                                .disabled(imagePackLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chat.running || models.isTransferring || images.downloading)
                                .accessibilityIdentifier("addImagePackLink")
                            }
                        }
                        if let error = images.error {
                            Text(AppText.local(error)).font(.caption).foregroundStyle(.orange)
                                .accessibilityIdentifier("imagePackError")
                        }
                    }
                    .padding(.vertical, 6)
                    .buttonStyle(.borderless)
                    .fileImporter(isPresented: $choosingImagePack, allowedContentTypes: [.zip, .folder]) { result in
                        if case .success(let url) = result { images.importPack(from: url) }
                    }
                }.listRowBackground(KeelStyle.surface)
                Section("Narration") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(NarrationVoicePack.name).font(.headline)
                            Spacer()
                            if narration.installed {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(KeelStyle.accent)
                            }
                        }
                        Text("Reads the lines of a short video aloud on this \(KeelDevice.name), in one of \(NarrationVoicePack.voices.count) English voices. No internet once downloaded. The chat model steps aside while it speaks.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text("About \(ByteCountFormatter.string(fromByteCount: NarrationVoicePack.approximateBytes, countStyle: .file)) · On-device · \(NarrationVoicePack.engine)")
                            .font(.caption).foregroundStyle(.secondary)
                        if let reason = NarrationVoiceStore.unsupportedReason {
                            Text(reason).font(.caption).foregroundStyle(.orange)
                        } else if let progress = narration.progress {
                            ProgressView(value: progress)
                            HStack {
                                Text(progress >= 0.95 ? "Setting up the voice…" : "Downloading \(Int(progress * 100))%")
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Stop") { narration.cancel() }
                            }
                        } else if narration.installed {
                            Button("Remove", role: .destructive) { narration.remove() }.disabled(chat.running)
                        } else {
                            Button("Download narration voice") { narration.download { await chat.unloadModelsNow() } }
                                .disabled(chat.running || models.isTransferring || images.downloading)
                                .accessibilityIdentifier("downloadNarrationVoice")
                        }
                    }.padding(.vertical, 8).buttonStyle(.borderless)
                    ForEach(narration.customVoices) { voice in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(voice.name).font(.subheadline.weight(.medium))
                                Text("\(voice.sourceFormat.uppercased()) · \(voice.sourceLabel)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Remove", role: .destructive) { narration.removeCustomVoice(voice.id) }
                                .disabled(chat.running || narration.isImportingVoice)
                        }.padding(.vertical, 4).buttonStyle(.borderless)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Import a custom Kokoro-82M voice (.bin, .json or .npy) from Files or a public Hugging Face link. Uses the on-device Kokoro engine with no extra download.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let status = narration.importingVoice {
                            HStack {
                                ProgressView().tint(KeelStyle.accent)
                                Text(status).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Cancel") { narration.cancelVoiceImport() }
                            }
                        } else {
                            Button { choosingVoiceFile = true } label: {
                                Label("Import Kokoro voice (.bin, .json, .npy)", systemImage: "waveform.badge.plus")
                            }
                            .disabled(chat.running || narration.isImportingVoice)
                            .accessibilityIdentifier("importKokoroVoiceFile")
                            HStack {
                                TextField("Or paste a Hugging Face voice link", text: $voiceLink)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                                    .accessibilityIdentifier("kokoroVoiceLink")
                                Button("Add") {
                                    narration.importVoice(link: voiceLink)
                                    if narration.isImportingVoice { voiceLink = "" }
                                }
                                .disabled(voiceLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chat.running || narration.isImportingVoice)
                                .accessibilityIdentifier("addKokoroVoiceLink")
                            }
                        }
                        if let error = narration.error {
                            Text(AppText.local(error)).font(.caption).foregroundStyle(.orange)
                                .accessibilityIdentifier("narrationVoiceError")
                        }
                    }
                    .padding(.vertical, 6)
                    .buttonStyle(.borderless)
                    .fileImporter(isPresented: $choosingVoiceFile, allowedContentTypes: kokoroVoiceContentTypes) { result in
                        if case .success(let url) = result { narration.importVoice(from: url) }
                    }
                }.listRowBackground(KeelStyle.surface)
                Section("Search") {
                    let model = LocalModel.search
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(model.name).font(.headline)
                            Spacer()
                            if models.installed.contains(model.id) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(KeelStyle.accent)
                            }
                        }
                        Text(AppText.local(model.detail)).font(.subheadline).foregroundStyle(.secondary)
                        Text("\(ByteCountFormatter.string(fromByteCount: model.downloadBytes, countStyle: .file)) · On-device · EmbeddingGemma")
                            .font(.caption).foregroundStyle(.secondary)
                        if models.downloading == model.id {
                            ProgressView(value: models.progress)
                            HStack {
                                Text(models.verifying ? "Verifying download…" : "Downloading \(Int(models.progress * 100))%")
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Pause") { models.cancel() }
                            }
                        } else if models.installed.contains(model.id) {
                            HStack {
                                Text("On. Keel can look through earlier chats and files in plain chats.")
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Remove", role: .destructive) { discardPartial = false; removal = model.id }
                                    .disabled(chat.running || models.isTransferring)
                            }
                        } else if let bytes = models.partialBytes[model.id] {
                            Text("\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) saved on this \(KeelDevice.name)")
                                .font(.caption).foregroundStyle(.secondary)
                            Button(bytes >= model.downloadBytes ? "Verify download" : "Resume download") { models.install(model) }
                                .disabled(models.isTransferring || chat.running)
                            Button("Discard partial download", role: .destructive) { discardPartial = true; removal = model.id }
                                .disabled(models.isTransferring || chat.running)
                        } else {
                            Button("Download search model") { models.install(model) }
                                .disabled(models.isTransferring || chat.running)
                                .accessibilityIdentifier("downloadSearchModel")
                        }
                    }.padding(.vertical, 8).buttonStyle(.borderless)
                }.listRowBackground(KeelStyle.surface)
                Section("Bring your own model") {
                    Text("Import a .gguf file from Files or a public Hugging Face link. Keel reads its header first: Qwen, LFM and MiniCPM models that fit this \(KeelDevice.name)'s memory can be added. How well a model uses tools is up to the model.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let status = models.importing {
                        HStack {
                            ProgressView().tint(KeelStyle.accent)
                            Text(status).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Cancel") { models.cancel() }
                        }
                    } else {
                        Button { choosingFile = true } label: { Label("Import a .gguf file", systemImage: "square.and.arrow.down") }
                            .disabled(chat.running || models.isTransferring)
                            .accessibilityIdentifier("importModelFile")
                        HStack {
                            TextField("Or paste a Hugging Face .gguf link", text: $link)
                                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                                .accessibilityIdentifier("modelLink")
                            Button("Add") {
                                models.importModel(link: link)
                                if models.importing != nil { link = "" }
                            }
                                .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chat.running || models.isTransferring)
                                .accessibilityIdentifier("addModelLink")
                        }
                    }
                }.listRowBackground(KeelStyle.surface)
                if let error = models.error {
                    Section {
                        Text(AppText.local(error)).foregroundStyle(.orange).accessibilityIdentifier("modelDownloadError")
                        if let model = models.failedModel {
                            Button("Retry \(model.name)") { models.install(model) }
                                .disabled(models.isTransferring || chat.running)
                                .accessibilityIdentifier("retryModel-\(model.id)")
                        }
                        if let detail = models.failureDetail {
                            DisclosureGroup("Download details") { Text(detail).font(.caption).textSelection(.enabled) }
                        }
                    }
                }
                Section("Discover") {
                    NavigationLink {
                        HardwareTrendingView()
                    } label: {
                        Label("Trending for your hardware", systemImage: "flame")
                    }.accessibilityIdentifier("openHardwareTrending")
                }.listRowBackground(KeelStyle.surface)
                Section {
                    let capOptions = ContextWindowCap.selectableOptions(forModelDefault: models.current.contextSize)
                    Picker("Context window", selection: $chat.contextWindowCap) {
                        ForEach(capOptions) { cap in
                            Text(cap.label).tag(cap)
                        }
                    }
                    .disabled(chat.running)
                    .accessibilityIdentifier("contextWindowCapPicker")
                    NavigationLink {
                        RuntimeBenchmarkView()
                    } label: {
                        Label("Runtime benchmark (llama.cpp vs MLX)", systemImage: "speedometer")
                    }.accessibilityIdentifier("openRuntimeBenchmark")
                } header: {
                    Text("Advanced")
                } footer: {
                    Text("\(AppText.local(chat.contextWindowCap.detail)) Compare llama.cpp and MLX speed on this \(KeelDevice.name), or try the experimental MLX option.")
                }.listRowBackground(KeelStyle.surface)
                if let reason = AppleModelRunner.unavailableReason, !models.catalog.contains(where: \.isSystem) {
                    Section("Apple on-device model") {
                        Text(reason).font(.footnote).foregroundStyle(.secondary)
                    }.listRowBackground(KeelStyle.surface)
                }
                Section {
                    Label("Downloads resume from where they stopped if interrupted. On iOS 26, downloads and llama.cpp replies can continue in the background (replies move to the CPU and run slower); on older iOS, keep Keel open.", systemImage: KeelDevice.symbol)
                    Text("Try the small models on the same tasks. Speed, tool reliability and heat depend on the model and your \(KeelDevice.name).")
                }.font(.footnote).foregroundStyle(.secondary)
            }.scrollContentBackground(.hidden).background(KeelStyle.background).navigationTitle("Models")
                .fileImporter(isPresented: $choosingFile, allowedContentTypes: [UTType(filenameExtension: "gguf", conformingTo: .data) ?? .data]) { result in
                    if case .success(let url) = result { models.importModel(from: url) }
                }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .onAppear { hardware.reloadCalibration() }
                .alert(discardPartial ? "Discard this partial download? You will need to download it again." : "Remove this downloaded model?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { identifier in
                    Button(discardPartial ? "Discard download" : "Remove model", role: .destructive) {
                        if let model = (models.catalog + LocalModel.utilities).first(where: { $0.id == identifier }) {
                            if discardPartial { models.discardPartial(model) }
                            else if model.isImported { Task { await chat.unloadModelsNow(); models.removeImported(model.id) } }
                            else { Task { await chat.unloadModelsNow(); models.remove(model) } }
                        }
                        removal = nil
                    }
                    Button("Cancel", role: .cancel) { removal = nil }
                }
        }
    }

    @ViewBuilder
    private func modelCard(_ model: LocalModel, recommendation: ModelRecommendation, featured: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.name).font(.headline)
                if featured {
                    Text("Use this")
                        .font(.caption2.weight(.semibold)).foregroundStyle(KeelStyle.background)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(KeelStyle.accent, in: Capsule())
                        .accessibilityIdentifier("recommended-\(model.id)")
                }
                Spacer()
                if models.installed.contains(model.id) {
                    Image(systemName: models.selected == model.id ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                        .foregroundStyle(KeelStyle.accent)
                }
            }
            Text(recommendationSentence(recommendation))
                .font(.subheadline)
                .foregroundStyle(.primary)
                .accessibilityIdentifier("recommendationHeadline-\(model.id)")
            Text(AppText.local(model.detail)).font(.subheadline).foregroundStyle(.secondary)
            Text(model.isSystem ? String(localized: "No download · On-device · Built into iOS")
                 : ByteCountFormatter.string(fromByteCount: model.downloadBytes, countStyle: .file) + " · " + String(localized: "On-device"))
                .font(.caption).foregroundStyle(.secondary)
            if models.downloading == model.id {
                ProgressView(value: models.progress).tint(KeelStyle.accent)
                HStack {
                    Text(downloadStatus(for: model))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Pause") { models.cancel() }
                        .accessibilityIdentifier("pauseModelDownload")
                }
            } else if models.installed.contains(model.id) {
                HStack {
                    Button(models.selected == model.id ? "Selected" : "Use model") {
                        models.selected = model.id
                        Task { await chat.unloadModelsNow() }
                    }.disabled(chat.running || models.isTransferring || models.selected == model.id)
                    Spacer()
                    if !model.isSystem {
                        Button("Remove", role: .destructive) { discardPartial = false; removal = model.id }
                            .disabled(chat.running || models.isTransferring)
                    }
                }
            } else if model.isImported {
                Text("The model file is missing. Remove it here and import it again.")
                    .font(.caption).foregroundStyle(.orange)
                Button("Remove", role: .destructive) { discardPartial = false; removal = model.id }
                    .disabled(chat.running || models.isTransferring)
            } else {
                if let bytes = models.partialBytes[model.id] {
                    Text("\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) saved on this \(KeelDevice.name)")
                        .font(.caption).foregroundStyle(.secondary)
                    Button(bytes >= model.downloadBytes ? "Verify download" : "Resume download") { models.install(model) }
                        .accessibilityIdentifier("resumeModel-\(model.id)")
                        .disabled(!recommendation.fits || models.isTransferring || chat.running)
                    Button("Discard partial download", role: .destructive) { discardPartial = true; removal = model.id }
                        .accessibilityIdentifier("discardModel-\(model.id)")
                        .disabled(models.isTransferring || chat.running)
                } else {
                    Button("Download \(model.name)") { models.install(model) }
                        .disabled(!recommendation.fits || models.isTransferring || chat.running)
                }
            }
        }.padding(.vertical, 8).buttonStyle(.borderless)
    }

    /// One sentence. The ranked list already picked a single model to lead with.
    private func recommendationSentence(_ recommendation: ModelRecommendation) -> String {
        guard recommendation.fits else { return AppText.local(recommendation.plainHeadline) }
        let rate = max(1, Int(recommendation.calibratedSpeed.tokensPerSecond.rounded()))
        let measured = recommendation.calibratedSpeed.isMeasured ? " " + String(localized: "Measured on this \(KeelDevice.name).") : ""
        let device = recommendation.plainBadges.first { $0.hasPrefix("Fits your ") }.map { String($0.dropFirst("Fits your ".count)) } ?? KeelDevice.name
        let memory = String(localized: "Uses about \(ModelFitEstimator.formatGB(recommendation.fit.requiredBytes)) of \(ModelFitEstimator.formatGB(recommendation.fit.budgetBytes)).")
        let fits = String(localized: "Fits your \(device). About \(rate) tokens a second.")
        return "\(AppText.local(recommendation.capabilityLabel)). \(AppText.local(recommendation.speedLabel)). \(fits)\(measured) \(memory)"
    }

    private func downloadStatus(for model: LocalModel) -> String {
        if models.verifying { return String(localized: "Checking the download…") }
        if models.restarting { return String(localized: "Starting the download again…") }
        let total = model.downloadBytes
        let have = Int64((min(max(models.progress, 0), 1) * Double(total)).rounded())
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return String(localized: "\(formatter.string(fromByteCount: have)) of \(formatter.string(fromByteCount: total))")
    }
}

struct AttachmentChipView: View {
    let attachment: Attachment
    var isRoom = false
    var onOpen: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil

    private var details: some View {
        HStack(spacing: 8) {
            Image(systemName: iconName)
                .font(.subheadline)
                .foregroundStyle(KeelStyle.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(isRoom ? String(localized: "View floor plan") : attachment.filename)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 160, alignment: .leading)

                HStack(spacing: 4) {
                    if isRoom {
                        Text(attachment.filename).lineLimit(1)
                    } else {
                        Text(attachment.formattedByteSize)
                        Text("·")
                        Text("~\(estimatedTokens(attachment.extractedText)) tokens")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

        }
    }

    var body: some View {
        HStack(spacing: 8) {
            if let onOpen {
                Button(action: onOpen) { details }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isRoom ? "View floor plan" : "Play \(attachment.filename)")
            } else {
                details
            }
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(attachment.filename)")
                .accessibilityIdentifier("removeAttachment_\(attachment.id.uuidString)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(KeelStyle.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(KeelStyle.accent.opacity(0.22)))
    }

    private var iconName: String {
        if isRoom { return "square.grid.2x2" }
        if attachment.source == .video { return "play.rectangle" }
        if attachment.source == .audio { return "waveform" }
        if attachment.imageID != nil { return "photo" }
        switch attachment.kind {
        case .photoOCR:
            return "text.viewfinder"
        case .csv:
            return "tablecells"
        case .pdf:
            return "doc.richtext"
        case .markdown:
            return "doc.text"
        case .text:
            let ext = AttachmentMIMEDetector.fileExtension(attachment.filename)
            if ["swift", "js", "ts", "py", "json", "html", "css"].contains(ext) {
                return "curlybraces"
            }
            return "doc.text"
        case .unsupported:
            return "doc"
        }
    }

    private func estimatedTokens(_ text: String) -> String {
        let tokens = max(1, Int((Double(text.unicodeScalars.count) / 3.8).rounded(.up)) + 4)
        if tokens >= 1000 {
            return String(format: "%.1fk", Double(tokens) / 1000.0)
        }
        return "\(tokens)"
    }
}

private struct ClipPlayerView: View {
    let attachment: Attachment
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            Group {
                if let player {
                    VideoPlayer(player: player)
                        .accessibilityIdentifier("sharedClipPlayer")
                } else {
                    ContentUnavailableView("Clip unavailable", systemImage: "film")
                }
            }
            .navigationTitle(attachment.filename)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .onAppear {
            let url = ClipAttachment.clipURL(for: attachment)
            if FileManager.default.fileExists(atPath: url.path) { player = AVPlayer(url: url) }
        }
        .onDisappear { player?.pause() }
    }
}

struct AttachmentLoadingChipView: View {
    let title: String
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .scaleEffect(0.7)
                .tint(KeelStyle.accent)

            Text(AppText.local(title.isEmpty ? "Processing…" : title))
                .font(.caption)
                .foregroundStyle(KeelStyle.accent)

            Button(action: onCancel) {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel processing")
            .accessibilityIdentifier("cancelAttachmentProcessing")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(KeelStyle.accent.opacity(0.35)))
    }
}

private struct ImagePresetChoices: View {
    @ObservedObject var images: ImageModelStore
    let busy: Bool

    var body: some View {
        ForEach(ImagePreset.options) { preset in
            if !images.importedPacks.contains(where: { ImagePreset.matching(source: $0.sourceLabel)?.id == preset.id }) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(preset.name).font(.headline)
                    Text(ImportedImagePack.inferEngine(from: preset.repository) == .lcm
                         ? "Try portraits and everyday scenes. Uses 8 LCM steps."
                         : "Try lighting and reflections. Uses 20 steps and may take longer.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let url = URL(string: preset.link) {
                        Link(preset.credit, destination: url).font(.caption)
                    }
                    let size = ByteCountFormatter.string(fromByteCount: preset.bytes, countStyle: .file)
                    let fits = ImageRequest.fits(
                        imageModelBytes: UInt64(preset.bytes),
                        physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory
                    )
                    if fits {
                        Button("Download and use (\(size))") { images.importPack(link: preset.link) }
                            .disabled(busy || images.downloading || images.importedPacks.count >= ImportedImagePack.limit)
                            .accessibilityIdentifier("imagePreset-" + preset.repository)
                    } else {
                        Text("Needs more memory than this \(KeelDevice.name) has (\(size)).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 6).buttonStyle(.borderless)
            }
        }
    }
}

private struct ThoughtDisclosureView: View {
    let thought: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain.head.profile")
                        .font(.caption.weight(.semibold))
                    Text(expanded ? "Hide thought" : "Thought")
                        .font(.caption.weight(.semibold))
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(KeelStyle.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(KeelStyle.hairline))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "Hide thought" : "Show thought")
            .accessibilityIdentifier("thoughtDisclosureButton")

            if expanded {
                Text(thought)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: KeelStyle.cardRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: KeelStyle.cardRadius, style: .continuous).strokeBorder(KeelStyle.hairline))
                    .accessibilityIdentifier("thoughtDisclosureText")
            }
        }
    }
}
