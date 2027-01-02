import SwiftUI

/// Screens reached from the menu. Each opens as a sheet over the chat.
enum ShellDestination: String, Identifiable {
    case models, customize, connections, about, hostWorkspace, hostApprovals, computerChat, library, apps, projects, scheduled, studio, images, videos, carousels, decide
    var id: String { rawValue }
}

@MainActor
struct ContentView: View {
    @EnvironmentObject private var workspace: Workspace
    @EnvironmentObject private var computer: ComputerHostStore
    @EnvironmentObject private var models: ModelLibrary
    @EnvironmentObject private var imageModels: ImageModelStore
    @EnvironmentObject private var decide: DecideSession
    @EnvironmentObject private var chat: LocalChat
    @EnvironmentObject private var notifications: TaskNotifications
    @ObservedObject private var intents = IntentInbox.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var destination: ShellDestination?
    @State private var menuOpen = false
    @State private var command = "git status --short"
    @State private var pty = false
    @State private var confirmation: Approval?
    @State private var showingQRScanner = false
    @State private var pairingLinkDraft = ""
    /// Photos shared from another app for the Videos or Carousels screen.
    @State private var sharedStudio: (photos: [Data], about: String)?
    /// Destination queued until an already-open sheet finishes dismissing.
    @State private var pendingDestination: ShellDestination?

    var body: some View {
        ZStack(alignment: .leading) {
            LocalChatView(chooseModel: { destination = .models }, openMenu: { setMenu(true) })
            if menuOpen {
                Color.black.opacity(0.4).ignoresSafeArea()
                    .onTapGesture { setMenu(false) }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                SidebarView(hostConnected: workspace.status != nil, approvals: workspace.approvals.count,
                            open: { target in setMenu(false); sharedStudio = nil; destination = target },
                            close: { setMenu(false) })
                    .frame(maxWidth: 320)
                    .transition(.move(edge: .leading))
            }
        }
        .tint(KeelStyle.accent)
        .sheet(item: $destination, onDismiss: {
            if let next = pendingDestination {
                pendingDestination = nil
                destination = next
            } else {
                sharedStudio = nil
            }
        }) { target in
            switch target {
            case .models: ModelLibraryView(openComputer: { destination = .computerChat })
            case .customize: CustomizeView { destination = .about }
            case .library: LibraryView()
            case .apps: AppsView(opened: { setMenu(false) }, openStudio: { sharedStudio = nil; destination = $0 })
            case .projects: ProjectsView { setMenu(false) }
            case .scheduled: ScheduledView(opened: { setMenu(false) }, openComputerChat: { destination = .computerChat })
            case .studio: CreativeStudioView()
            case .images: CreativeStudioView(start: .image)
            case .videos: CreativeStudioView(start: .video, shared: sharedStudio?.photos ?? [], sharedAbout: sharedStudio?.about ?? "")
            case .carousels: CreativeStudioView(start: .carousel, shared: sharedStudio?.photos ?? [], sharedAbout: sharedStudio?.about ?? "")
            case .decide: DecideView()
            case .connections: connection
            case .about: AboutView()
            case .hostWorkspace: terminal
            case .hostApprovals: approvals
            case .computerChat: ComputerChatView()
            }
        }
        .onChange(of: workspace.status != nil) { _, connected in
            if !connected, let current = destination, [.hostWorkspace, .hostApprovals].contains(current) {
                destination = .connections
            }
        }
        .onChange(of: scenePhase) { _, phase in
            chat.sceneDidChange(phase)
            models.sceneDidChange(phase)
            imageModels.sceneDidChange(phase)
            computer.sceneDidChange(phase)
            openComputerNotice()
            startTappedTask()
            startIntent()
            answerWaiting()
        }
        .onAppear {
            chat.sceneDidChange(scenePhase)
            openShare(chat.incomingShare)
            models.sceneDidChange(scenePhase)
            imageModels.sceneDidChange(scenePhase)
            computer.sceneDidChange(scenePhase)
            openComputerNotice()
            startTappedTask()
            intents.takeSelfTestPrompt()
            startIntent()
            answerWaiting()
        }
        .onChange(of: notifications.pending) { _, _ in startTappedTask() }
        .onChange(of: notifications.pendingComputerThread) { _, _ in openComputerNotice() }
        .onChange(of: intents.pending) { _, _ in startIntent() }
        .onChange(of: chat.incomingShare) { _, item in openShare(item) }
        .onChange(of: chat.running) { _, running in
            if !running { openShare(chat.incomingShare) }
            startTappedTask()
            startIntent()
            answerWaiting()
        }
        .onChange(of: models.selected) { _, _ in startTappedTask(); startIntent(); answerWaiting() }
        .onChange(of: models.installed) { _, _ in startTappedTask(); startIntent(); answerWaiting() }
        .onChange(of: chat.activeTaskID) { _, _ in answerWaiting() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            chat.stop(reason: String(localized: "Your \(KeelDevice.name) is low on memory. Try a smaller model or close other apps."), lowMemory: true)
            chat.unloadModels()
            decide.handleMemoryWarning()
        }
    }

    /// Opens the session a tapped notification is about.
    private func openComputerNotice() {
        guard scenePhase == .active, let thread = notifications.pendingComputerThread else { return }
        notifications.pendingComputerThread = nil
        guard computer.isPaired else { return }
        menuOpen = false
        Task { await computer.openThread(id: thread) }
        if destination == nil {
            destination = .computerChat
        } else if destination != .computerChat {
            pendingDestination = .computerChat
            destination = nil
        }
    }

    /// Something sent from another app's share sheet: photos for a video or
    /// carousel open that studio with them picked; anything else opens in a new chat.
    private func openShare(_ item: SharedItem?) {
        guard let item, !chat.running else { return }
        chat.incomingShare = nil
        menuOpen = false
        if item.action == .video || item.action == .carousel, let root = chat.sharedInboxRoot {
            let folder = SharedInbox.folder(item.id, in: root)
            let photos = item.photos.compactMap { try? Data(contentsOf: folder.appendingPathComponent($0)) }
            if !photos.isEmpty {
                let target: ShellDestination = item.action == .carousel ? .carousels : .videos
                sharedStudio = (photos, item.text ?? "")
                if destination != nil {
                    pendingDestination = target
                    destination = nil
                } else {
                    destination = target
                }
                return
            }
        }
        destination = nil
        chat.openShareInChat(item)
    }

    private func startTappedTask() {
        guard scenePhase == .active, let launch = notifications.pending, !chat.running else { return }
        guard chat.tasks.contains(where: { $0.id == launch.taskID }) else {
            notifications.pending = nil
            chat.error = "This scheduled chat no longer exists."
            return
        }
        guard models.installed.contains(models.selected) else {
            chat.error = "Install or select a downloaded model to start your scheduled task."
            return
        }
        menuOpen = false; destination = nil
        notifications.startPending(in: chat, model: models.current, path: models.path(models.current), active: true)
    }

    /// Siri, Spotlight or the Shortcuts app asked for a chat. Waits for a running
    /// reply to finish; a question asked before any model is ready waits in its chat.
    private func startIntent() {
        guard scenePhase == .active, let request = intents.pending, !chat.running else { return }
        intents.pending = nil
        menuOpen = false; destination = nil
        guard chat.newChat() else { return }
        // Without a model there is nobody to talk to: the new chat offers the download.
        if request == .talk { intents.startsTalking = models.installed.contains(models.selected) }
        if case .ask(let question) = request {
            chat.send(question, attachments: [], model: models.current, path: models.path(models.current),
                      ready: models.installed.contains(models.selected))
        }
    }

    /// The question typed while the first model was downloading. Only in the
    /// chat on screen and with the app open: a model must not start behind the user.
    private func answerWaiting() {
        guard scenePhase == .active, chat.waitingForModel, !chat.running,
              models.installed.contains(models.selected) else { return }
        chat.answerWaiting(model: models.current, path: models.path(models.current))
    }

    private func setMenu(_ open: Bool) {
        withAnimation(.easeOut(duration: 0.2)) { menuOpen = open }
    }

    /// Gateway errors are shown from inside each sheet: an alert attached to
    /// the chat underneath cannot appear while a sheet covers it.
    private func gatewayAlert<Content: View>(_ content: Content) -> some View {
        content.alert("Gateway", isPresented: Binding(get: { workspace.error != nil }, set: { if !$0 { workspace.error = nil } })) {
            Button("OK") { workspace.error = nil }
        } message: { Text(workspace.error ?? "") }
    }

    private var done: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { destination = nil } }
    }

    private var approvalReview: some View {
        Group {
            if let approval = confirmation {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            Text("Review this action").font(.title2.bold())
                            Text(approval.command).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                            if let reason = approval.reason { Text(reason).foregroundStyle(.secondary) }
                            Text("This will run on your connected gateway’s workspace.")
                            Button("Approve action", role: .destructive) {
                                confirmation = nil
                                Task { await workspace.decide(approval, approved: true) }
                            }.buttonStyle(.borderedProminent)
                        }.padding()
                    }
                    .toolbar { Button("Cancel") { confirmation = nil } }
                }
            }
        }
    }

    private var connection: some View {
        gatewayAlert(NavigationStack {
            Form { Group {
                Section {
                    Label("On this \(KeelDevice.name)", systemImage: KeelDevice.symbol)
                        .font(.headline).padding(.vertical, 8)
                    Text("Chat and work with your files on this \(KeelDevice.name). Connect other tools when you need them.")
                        .foregroundStyle(.secondary)
                }
                Section("Local model") {
                    Button("Choose a local model") { destination = .models }
                }
                Section {
                    NavigationLink { MCPConnectorsView() } label: {
                        connectionRow("Connectors", "puzzlepiece.extension",
                                      chat.connectors.isEmpty ? "Notion, Linear, Jira and more"
                                          : chat.connectors.map(\.name).joined(separator: ", "))
                    }.accessibilityIdentifier("openMCPConnectors")
                    NavigationLink {
                        githubRepository
                    } label: {
                        connectionRow("GitHub", "chevron.left.forwardslash.chevron.right", "Work on a repository in a chat")
                    }.accessibilityIdentifier("openGitHubRepository")
                    NavigationLink { WebSearchSettingsView() } label: {
                        connectionRow("Web search", "magnifyingglass", "Let a chat look things up")
                    }.accessibilityIdentifier("openWebSearchSettings")
                } header: {
                    Text("Services")
                } footer: {
                    Text("All optional. You sign in on each service's own page; Keel keeps the connection in Keychain.")
                }
                Section {
                    if computer.isPaired {
                        Button { destination = .computerChat } label: {
                            connectionRow(
                                computer.displayName,
                                "desktopcomputer",
                                "\(computer.modelLabel) · \(computer.activeTurnCount) running"
                            )
                        }
                        .badge(computer.pendingApprovalCount)
                        .accessibilityIdentifier("openPairedComputer")
                    }
                    NavigationLink { pairing } label: {
                        Label(computer.isPaired ? "Computer pairing settings" : "Pair a computer", systemImage: "qrcode.viewfinder")
                    }.accessibilityIdentifier("advancedPairing")
                } header: {
                    Text("Advanced")
                } footer: {
                    Text("Optional: scan a QR code from Keel Desktop to delegate heavy or 24/7 tasks to your computer while this \(KeelDevice.name) stays free for local chats.")
                }
                if let status = workspace.status {
                    Section("Connected host") {
                        Button { destination = .hostWorkspace } label: {
                            Label("Host workspace", systemImage: "terminal")
                        }.accessibilityIdentifier("hostWorkspace")
                        Button { destination = .hostApprovals } label: {
                            Label("Host approvals", systemImage: "checkmark.shield")
                        }.badge(workspace.approvals.count).accessibilityIdentifier("hostApprovals")
                        LabeledContent("Gateway", value: status.status)
                        LabeledContent("Execution", value: status.execution_mode)
                        LabeledContent("Policy", value: status.approval_policy)
                        Text(status.workspace_path).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        if !status.workspace_safe { Label("Gateway workspace needs configuration", systemImage: "exclamationmark.triangle") }
                        Button("Refresh status") { Task { await workspace.refresh() } }.disabled(workspace.busy)
                        Button("Disconnect", action: disconnectHost).disabled(workspace.busy)
                    }
                }
                if !workspace.token.isEmpty {
                    Button("Forget saved connection", role: .destructive) { workspace.forget() }.disabled(workspace.busy)
                }
                }.listRowBackground(KeelStyle.surface)
            }.scrollContentBackground(.hidden).background(KeelStyle.background).navigationTitle("Connections")
                .toolbar { done }
        })
    }

    private func connectionRow(_ title: String, _ symbol: String, _ detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(AppText.local(title))
                Text(AppText.local(detail)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        } icon: { Image(systemName: symbol) }
    }

    @ViewBuilder private var githubRepository: some View {
        if chat.messages.isEmpty && !chat.running && !chat.storageUnreadable {
            RepositoryView { snapshot in
                if chat.attach(snapshot) { destination = nil }
            }
        } else {
            RepositoryView()
        }
    }

    /// Paired mode: scan a QR code from Keel Desktop (or paste a `keelpair://v1` link),
    /// with the manual legacy gateway option kept below. No core feature depends on it.
    private var pairing: some View {
        Form { Group {
            Section {
                Button {
                    showingQRScanner = true
                } label: {
                    Label(computer.isPaired ? "Scan a new QR code" : "Scan QR code from Keel Desktop", systemImage: "qrcode.viewfinder")
                        .fontWeight(.semibold)
                }
                .disabled(computer.busy)
                .accessibilityIdentifier("scanComputerQR")
                HStack(spacing: 8) {
                    TextField("Paste keelpair://v1 link", text: $pairingLinkDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("computerPairingLink")
                    Button(computer.busy ? "…" : "Pair") {
                        let link = pairingLinkDraft
                        Task {
                            if await computer.pair(rawURI: link) {
                                pairingLinkDraft = ""
                            }
                        }
                    }
                    .disabled(computer.busy || pairingLinkDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("pairComputerLink")
                }
                if let err = computer.error {
                    Text(err).font(.footnote).foregroundStyle(.orange)
                }
            } header: {
                Text("Keel Desktop (QR pairing)")
            }
            if computer.isPaired {
                Section("Paired computer") {
                    LabeledContent("Computer", value: computer.displayName)
                    LabeledContent("Model", value: computer.modelLabel)
                    LabeledContent("Status", value: computer.online ? "Online" : "Offline")
                    Button { destination = .computerChat } label: {
                        Label("Open computer chat", systemImage: "desktopcomputer")
                    }
                    Toggle("Notify me when it needs me", isOn: Binding(
                        get: { computer.notifies },
                        set: { on in Task { await computer.setNotifies(on) } }
                    ))
                    .accessibilityIdentifier("computerNotifies")
                    Text("Keel checks now and then while it is closed, when this \(KeelDevice.name) can reach the computer. iOS decides how often, so it can take from 15 minutes to hours.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Refresh") { Task { await computer.refresh() } }.disabled(computer.busy)
                    Button("Forget computer", role: .destructive) { computer.forget() }.disabled(computer.busy)
                }
            }
            Section {
                Text("Manual gateway connection for running host commands and approvals directly.")
                    .font(.footnote).foregroundStyle(.secondary)
                TextField("https://your-gateway.ts.net", text: $workspace.address)
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().accessibilityIdentifier("gatewayAddress")
                SecureField("Gateway pairing token", text: $workspace.token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("gatewayToken")
                Button(workspace.busy ? "Connecting…" : "Connect") {
                    Task { await workspace.connect() }
                }.disabled(workspace.busy).accessibilityIdentifier("connectGateway")
            } header: {
                Text("Manual gateway")
            }.disabled(workspace.status != nil)
            }.listRowBackground(KeelStyle.surface)
        }.scrollContentBackground(.hidden).background(KeelStyle.background).navigationTitle("Pair a computer")
            .toolbar { done }
            .sheet(isPresented: $showingQRScanner) {
                QRScannerView { scanned in
                    Task {
                        if await computer.pair(rawURI: scanned) {
                            destination = .computerChat
                        }
                    }
                }
            }
    }

    private func disconnectHost() {
        destination = .connections
        workspace.disconnect()
    }

    private var terminal: some View {
        gatewayAlert(NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Commands execute on the connected host.").foregroundStyle(.secondary)
                TextField("Command", text: $command, axis: .vertical)
                    .font(.system(.body, design: .monospaced)).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().textFieldStyle(.roundedBorder)
                Toggle("Use host PTY", isOn: $pty)
                Button("Run command") { Task { await workspace.execute(command: command, pty: pty) } }
                    .buttonStyle(.borderedProminent).disabled(workspace.busy || workspace.status == nil || command.isEmpty)
                ScrollView([.horizontal, .vertical]) {
                    Text(workspace.output).font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
            }.padding().navigationTitle("Host workspace")
                .toolbar { Button("Disconnect", action: disconnectHost).disabled(workspace.busy) }
                .toolbar { done }
        })
    }

    private var approvals: some View {
        gatewayAlert(NavigationStack {
            List { Group {
                Section {
                    Text("Requests apply to the gateway’s shared workspace, including Keel sessions started elsewhere.")
                        .foregroundStyle(.secondary)
                }
                if workspace.approvals.isEmpty { Text("No pending approvals") }
                ForEach(workspace.approvals) { approval in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(approval.kind).font(.caption).foregroundStyle(KeelStyle.accent)
                        Text(approval.command).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        if let reason = approval.reason { Text(reason).foregroundStyle(.secondary) }
                        HStack {
                            Button("Review & approve") { confirmation = approval }.buttonStyle(.bordered)
                            Button("Deny", role: .destructive) { Task { await workspace.decide(approval, approved: false) } }
                                .buttonStyle(.bordered)
                        }.disabled(workspace.busy)
                    }.padding(.vertical, 8)
                }
                }.listRowBackground(KeelStyle.surface)
            }.scrollContentBackground(.hidden).background(KeelStyle.background)
            .refreshable { await workspace.refresh() }
            .toolbar { Button("Refresh") { Task { await workspace.refresh() } }.disabled(workspace.busy || workspace.status == nil) }
            .toolbar { NavigationLink("Changes") { diff } }
            .toolbar { done }
            .navigationTitle("Host approvals")
        }.sheet(isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } })) { approvalReview })
    }

    private var diff: some View {
        ScrollView([.horizontal, .vertical]) {
                Text(workspace.diff.isEmpty ? "No tracked-file changes." : workspace.diff)
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled).padding()
            }
            .toolbar { Button("Refresh") { Task { await workspace.loadDiff() } }.disabled(workspace.busy || workspace.status == nil) }
            .navigationTitle("Workspace diff")
    }
}
