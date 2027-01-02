import StableDiffusionCore
import SwiftUI
import os
#if canImport(KeelHarness)
import KeelHarness
#endif

struct ChatMessage: Codable, Identifiable {
    var id: UUID
    let role: String
    var text: String
    var note: String?
    /// Lets recovery offer a different model even after reopening this chat.
    var memoryFailureModelID: String?
    var isToolCall: Bool?
    var activity: String?
    var edit: TaskFileEdit?
    var roomPlanID: UUID?
    var attachments: [Attachment]?
    /// File name of a picture the agent made in this step (`ImageRuntime`).
    var image: String?
    /// File name of a short video the agent made in this step (`ShortVideoStore`).
    var video: String?
    /// What this tool result added to the chat's context (private data, outside
    /// text). Kept so the outbound-call rule carries over to later turns.
    var taint: TurnTaint?
    /// The raw text of a cut or stopped step, for Continue. Never shown or sent as is.
    var resume: PartialReply?
    /// Collapsed reasoning from `<think>...</think>` when Thinking was on.
    /// Shown on demand in the UI; never re-sent as model history.
    var thought: String?
    /// Sent before a model was ready; answered as soon as one is (`answerWaiting`).
    var waiting: Bool?
    /// Deterministic visual card attached to an instant offline reply.
    var visualCard: LiveVisualCard?

    enum CodingKeys: String, CodingKey {
        case id, role, text, note, memoryFailureModelID, isToolCall, activity, edit, roomPlanID
        case attachments, image, video, taint, resume, thought, waiting, visualCard
    }

    init(id: UUID = UUID(), role: String, text: String, note: String? = nil, isToolCall: Bool? = nil, activity: String? = nil, edit: TaskFileEdit? = nil, attachments: [Attachment]? = nil, visualCard: LiveVisualCard? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.note = note
        self.isToolCall = isToolCall
        self.activity = activity
        self.edit = edit
        self.attachments = attachments
        self.visualCard = visualCard
    }

    init(from decoder: Swift.Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        role = try container.decode(String.self, forKey: .role)
        text = try container.decode(String.self, forKey: .text)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        memoryFailureModelID = try container.decodeIfPresent(String.self, forKey: .memoryFailureModelID)
        isToolCall = try container.decodeIfPresent(Bool.self, forKey: .isToolCall)
        activity = try container.decodeIfPresent(String.self, forKey: .activity)
        edit = try container.decodeIfPresent(TaskFileEdit.self, forKey: .edit)
        roomPlanID = try container.decodeIfPresent(UUID.self, forKey: .roomPlanID)
        attachments = try container.decodeIfPresent([Attachment].self, forKey: .attachments)
        image = try container.decodeIfPresent(String.self, forKey: .image)
        video = try container.decodeIfPresent(String.self, forKey: .video)
        taint = try container.decodeIfPresent(TurnTaint.self, forKey: .taint)
        resume = try container.decodeIfPresent(PartialReply.self, forKey: .resume)
        thought = try container.decodeIfPresent(String.self, forKey: .thought)
        waiting = try container.decodeIfPresent(Bool.self, forKey: .waiting)
        // Decode optional card independently so damaged/incompatible card data
        // never breaks loading the message, chat, or entire archive.
        if container.contains(.visualCard),
           let decoded = try? container.decodeIfPresent(LiveVisualCard.self, forKey: .visualCard),
           decoded.isRenderable {
            visualCard = decoded
        } else {
            visualCard = nil
        }
    }
}

private enum ChatEvent: Sendable {
    case text(String)
    case prefill(Int, Int)
    case generated(Int)
}

@MainActor
final class LocalChat: ObservableObject {
    /// Grammar options used for constrained local tool calls: multi-call turns
    /// with order-independent parameters (duplicates and missing required params
    /// remain impossible).
    static let grammarOptions = ToolCallGrammar.Options.multiTurnFlexible

    @Published private(set) var tasks: [SavedTask] = []
    @Published private(set) var activeTaskID = UUID()
    @Published private(set) var storageUnreadable = false
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var repository: RepositorySnapshot?
    @Published private(set) var running = false {
        didSet { updateIdleTimer() }
    }
    private var scenePhase: ScenePhase = .active
    @Published private(set) var applyingEditID: UUID?
    @Published private(set) var publishState: PublishState?
    @Published private(set) var publishWorkflows: [GitHubRepository.Workflow] = []
    @Published private(set) var publishLogs: String?
    @Published private(set) var publishing = false
    @Published private(set) var phase = "" {
        didSet { if phase != oldValue { reportReplyProgress() } }
    }
    /// True while a reply carries on with the app in the background (iOS 26).
    @Published private(set) var continuingInBackground = false
    /// A Videos job that iOS agreed to keep running after the user leaves
    /// (iOS 26). While it runs, leaving the app moves the model to the CPU
    /// instead of unloading it.
    weak var studioWork: ContinuedWorkSession?
    @Published private(set) var directorMode = false
    @Published private(set) var thinkingEnabled = false
    /// Chat or Work for the chat on screen; apps and repository chats are Work.
    @Published private(set) var chatMode: ChatMode = .work
    /// Facts about the user kept across chats, each saved with their yes.
    @Published private(set) var memory = UserMemory()
    struct MemoryApproval: Identifiable {
        let id = UUID()
        let fact: String
    }
    @Published private(set) var pendingMemory: MemoryApproval?
    /// The reply paused at a tool-call check-in, waiting for "Keep going?".
    struct ContinueApproval: Identifiable {
        let id = UUID()
        let calls: Int
        let more: Int
    }
    @Published private(set) var pendingContinue: ContinueApproval?
    private var continueDecision: CheckedContinuation<Bool, Never>?
    private var memoryDecision: CheckedContinuation<Bool, Never>?
    /// Projects: groups of chats with shared instructions and read-only files.
    @Published private(set) var projects: [ChatProject] = []
    @Published private(set) var customInstructions = ""
    @Published private(set) var connectors: [MCPConnector.Server] = []
    @Published private(set) var enabledConnectorIDs: [String] = []
    @Published var error: String?
    struct SearchApproval: Identifiable {
        let id = UUID()
        let query: String
        let service: String
        init(query: String, service: String = "Web search") {
            self.query = query
            self.service = service
        }
    }
    @Published private(set) var pendingWebSearch: SearchApproval?
    private var searchDecision: CheckedContinuation<Bool, Never>?
    /// Optional user-selected context ceiling to reduce memory and heat on tight-RAM devices.
    @Published var contextWindowCap: ContextWindowCap = ContextWindowCap(rawValue: UserDefaults.standard.string(forKey: "keel.contextWindowCap") ?? "") ?? .auto {
        didSet {
            UserDefaults.standard.set(contextWindowCap.rawValue, forKey: "keel.contextWindowCap")
        }
    }
    func effectiveContextSize(for model: LocalModel) -> UInt32 {
        contextWindowCap.effectiveContextSize(modelDefault: model.contextSize)
    }
    /// Set when Apple's on-device safety filter refuses a prompt, so the UI can
    /// offer a 1-tap retry on a downloaded local GGUF model.
    /// Live context-window usage and thermal status for the active chat.
    @Published private(set) var contextMeter = ContextMeter(usedTokens: 0, contextSize: 0)
    /// Incoming prompt or file handed to Keel via `keelmobile://` or "Open in Keel Mobile".
    @Published var incomingDraftPrompt: String?
    @Published var incomingSharedFileURL: URL?
    @Published var sharedSocialVideoURL: URL?
    /// Bumped when something (the widget) asks for the keyboard in the message box.
    @Published var composerFocusRequests = 0
    /// Something sent from another app's share sheet, waiting to be opened.
    @Published var incomingShare: SharedItem?
    /// Where shares arrive (`SharedInbox`); nil without the App Group.
    var sharedInboxRoot: URL? = SharedInbox.root()
    /// Opt-in toggle (Customize) that offers Calendar & Reminders tools in plain chats.
    @Published var calendarToolsEnabled: Bool = UserDefaults.standard.bool(forKey: "keel.calendarToolsEnabled") {
        didSet { UserDefaults.standard.set(calendarToolsEnabled, forKey: "keel.calendarToolsEnabled") }
    }
    /// Opt-in toggle (Customize) that offers `contacts_search` in plain chats.
    @Published var contactsToolEnabled: Bool = UserDefaults.standard.bool(forKey: "keel.contactsToolEnabled") {
        didSet { UserDefaults.standard.set(contactsToolEnabled, forKey: "keel.contactsToolEnabled") }
    }
    /// Reply language choice (Customize): `""` matches the user's message, `"app"` follows the app language, or an ISO code.
    @Published var replyLanguage: String = ReplyLanguage.normalize(UserDefaults.standard.string(forKey: ReplyLanguage.storageKey) ?? "") {
        didSet {
            let normalized = ReplyLanguage.normalize(replyLanguage)
            if replyLanguage != normalized { replyLanguage = normalized; return }
            UserDefaults.standard.set(normalized, forKey: ReplyLanguage.storageKey)
        }
    }
    struct CalendarApproval: Identifiable {
        let id = UUID()
        let title: String
        let actionLabel: String
        let details: String
    }
    @Published private(set) var pendingCalendarApproval: CalendarApproval?
    private var calendarDecision: CheckedContinuation<Bool, Never>?
    /// Set when iOS sends a memory warning during an active turn so cancellation
    /// records `memoryFailureModelID` and surfaces the model-switch recovery UI.
    private var stoppedForLowMemory = false
    /// Shortcuts the user allowed in Customize; `run_shortcut` can name only these.
    @Published private(set) var allowedShortcuts: [String] = []
    struct ShortcutApproval: Identifiable {
        let id = UUID()
        let name: String
        let input: String?
    }
    @Published private(set) var pendingShortcut: ShortcutApproval?
    private var shortcutDecision: CheckedContinuation<Bool, Never>?
    /// The run waiting for the Shortcuts app to open Keel again.
    private var shortcutWait: (token: String, continuation: CheckedContinuation<ShortcutRun.Outcome, Never>)?
    /// Opens the Shortcuts app; tests record the link instead.
    private let openShortcut: @MainActor (URL) async -> Bool
    /// A connector action waiting for the user's yes: which service, which
    /// tool, and exactly what would be sent.
    struct ConnectorApproval: Identifiable {
        let id = UUID()
        let service: String
        let tool: String
        let details: String
        /// False when private data and outside text are both in the chat (`TurnTaint`).
        var allowAlways = true
        /// Shown in the prompt when "Always allow" is not offered.
        var reason: String? = nil
    }
    enum ConnectorDecision { case deny, once, always }
    @Published private(set) var pendingConnectorCall: ConnectorApproval?
    private var connectorDecision: CheckedContinuation<ConnectorDecision, Never>?
    private let connectorClient: MCPConnectorClient
    /// The user's repositories for `github_repos`; nil when GitHub is not connected.
    /// Folds kept between model steps, so a long chat is not re-read in full on every tool call.
    private var compaction: StickyCompaction?
    private let githubRepositories: () -> (@Sendable () async throws -> [GitHubTools.Repository])?
    /// The narration voice for short videos, or nil when it is not downloaded.
    private let narration: () -> (any NarrationSpeaking)?
    private var searchLinksTaskID: UUID?
    private var searchLinks: [String] = []
    private let searchKey: () throws -> String
    private let connectorsURL: URL
    let inference: LocalInference
    private let generator: any LocalGenerating
    /// The chat model writes a title after the first reply (`ChatTitle`). On
    /// for the app's own runtime; tests with a stand-in model turn it on
    /// themselves, so their request counts stay as they were.
    var writesModelTitles: Bool
    private let repositoryClient: (RepositoryID) throws -> GitHubRepository
    /// Keeps a chat's active tool routing pinned across turns so the system prompt
    /// prefix stays byte-identical (KV prefix cache preserved) and tools used earlier
    /// in the chat are never evicted mid-conversation.
    private var routingSession = ToolRoutingSession()
    /// Session settings for read_url; tests swap in a stub transport.
    private let webConfiguration: URLSessionConfiguration
    private struct DirectorBinding: Equatable {
        let taskID: UUID
        let snapshot: RepositorySnapshot
    }
    private var directorSession: DirectorSession?
    private var directorBinding: DirectorBinding?
    private var operation: Task<Void, Never>?
    private var cancellation: InferenceCancellation?
    private var transcript: URL
    private let workspaceDirectory: URL
    private let archiveWriter: ArchiveWriter
    private let backgroundAllowance: BackgroundAllowance
    /// The downloaded image model's folder, or nil: then `generate_image` is not offered.
    private let imageModel: () -> URL?
    private let imageRuntime = ImageRuntime()
    private let startContinued: ContinuedWork.Starter
    /// iOS's permission for the reply in progress to outlive the foreground.
    private var replyWork: ContinuedWorkSession?
    private var replyPieces = 0
    /// The downloaded search model, or nil: then `recall` is not offered.
    private let recallModel: () -> (model: Recall.Model, file: URL)?
    private let recallIndex: RecallIndex
    private let calibrationURL: URL
    /// The phone report's log (`PhoneMeasurements`); next to the transcript in tests.
    private let measurementsURL: URL
    var isHoldingBackgroundGrace: Bool { backgroundAllowance.isHoldingBackgroundTime }
    private var unreadable: Bool { storageUnreadable }
    var activeTitle: String { tasks.first(where: { $0.id == activeTaskID })?.title ?? "New task" }
    /// The project of the chat on screen, if any.
    var activeProject: ChatProject? {
        tasks.first(where: { $0.id == activeTaskID })?.projectID.flatMap { id in projects.first { $0.id == id } }
    }
    /// Beside the saved chats and named after them, so UI fixtures keep their own projects.
    private var projectsURL: URL { Self.projectsURL(beside: transcript) }
    private static func projectsURL(beside transcript: URL) -> URL {
        transcript.deletingLastPathComponent().appendingPathComponent(transcript.deletingPathExtension().lastPathComponent + "-projects.json")
    }
    /// The app the current chat was opened in, if any.
    var activeApp: AppPreset? { tasks.first(where: { $0.id == activeTaskID })?.app }
    /// Connectors currently switched on for this chat.
    var activeConnectors: [MCPConnector.Server] {
        guard repository == nil, activeApp == nil else { return [] }
        let enabled = Set(enabledConnectorIDs)
        return connectors.filter { enabled.contains($0.id) }
    }

    init(transcript: URL? = nil, generator: (any LocalGenerating)? = nil,
         repositoryClient: @escaping (RepositoryID) throws -> GitHubRepository = {
             try GitHubRepository(repository: $0, token: GitHubCredential.load())
         }, webConfiguration: URLSessionConfiguration = .ephemeral,
         searchKey: @escaping () throws -> String = { try WebSearchCredential.load() },
         connectorToken: (@Sendable (String) throws -> String)? = nil,
         githubRepositories: (@Sendable () async throws -> [GitHubTools.Repository])? = nil,
         backgroundAllowance: BackgroundAllowance? = nil,
         imageModel: @escaping () -> URL? = ImageModelStore.installedFolder,
         continuedWork: @escaping ContinuedWork.Starter = ContinuedWork.system,
         recallModel: @escaping () -> (model: Recall.Model, file: URL)? = LocalChat.installedRecallModel,
         recallCache: URL? = nil,
         narration: (() -> (any NarrationSpeaking)?)? = nil,
         openShortcut: @escaping @MainActor (URL) async -> Bool = { await UIApplication.shared.open($0) }) {
        self.openShortcut = openShortcut
        // Tests pass a stand-in voice; the app uses Kokoro once it is downloaded.
        self.narration = narration ?? { () -> (any NarrationSpeaking)? in
            guard NarrationVoiceStore.isInstalled else { return nil }
            return NarrationEngine()
        }
        self.imageModel = imageModel
        self.startContinued = continuedWork
        self.recallModel = recallModel
        self.recallIndex = RecallIndex(cacheURL: recallCache ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("recall-vectors.plist"))
        self.searchKey = searchKey
        if let githubRepositories {
            self.githubRepositories = { githubRepositories }
        } else {
            // Offered only while a GitHub connection is saved on this iPhone.
            self.githubRepositories = { GitHubCredential.contains() ? LocalChat.connectedRepositories : nil }
        }
        #if DEBUG && targetEnvironment(simulator)
        let connectorConfiguration = ConnectorUITestTransport.configuration() ?? webConfiguration
        #else
        let connectorConfiguration = webConfiguration
        #endif
        var secrets = MCPConnectorClient.Secrets.keychain
        if let connectorToken {
            // Tests supply the token and keep sign-in grants out of the device Keychain.
            secrets = MCPConnectorClient.Secrets(token: connectorToken, grant: { _ in nil }, saveGrant: { _, _ in })
        }
        connectorClient = MCPConnectorClient(transport: { [connectorConfiguration] request, limit in
            try await ReadURLTransfer.fetch(request, configuration: connectorConfiguration, limit: limit)
        }, secrets: secrets)
        self.webConfiguration = webConfiguration
        self.backgroundAllowance = backgroundAllowance ?? BackgroundAllowance()
        let runtime = LocalInference()
        inference = runtime; self.generator = generator ?? RuntimeRouter(llama: runtime)
        writesModelTitles = generator == nil
        self.repositoryClient = repositoryClient
        #if DEBUG && targetEnvironment(simulator)
        let fixture = transcript == nil ? (FileEditUITestFixture.transcript() ?? SearchActivityUITestFixture.transcript()) : nil
        #else
        let fixture: URL? = nil
        #endif
        self.transcript = transcript ?? fixture ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("chat.json")
        self.calibrationURL = transcript != nil
            ? self.transcript.deletingLastPathComponent().appendingPathComponent("speed-calibration.json")
            : HardwareRecommendationStore.calibrationFileURL()
        self.measurementsURL = transcript != nil
            ? self.transcript.deletingLastPathComponent().appendingPathComponent("phone-measurements.json")
            : PhoneMeasurements.url
        #if DEBUG && targetEnvironment(simulator)
        if transcript == nil, ProcessInfo.processInfo.arguments.contains("--saved-task-fixture") {
            self.transcript = self.transcript.deletingLastPathComponent().appendingPathComponent("saved-task-ui-fixture.json")
            if ProcessInfo.processInfo.arguments.contains("--reset-saved-task-fixture") {
                var first = SavedTask(title: "Explain the README", automaticTitle: false,
                                      messages: [ChatMessage(role: "user", text: "Explain the README"),
                                                 ChatMessage(role: "assistant", text: "Saved partial reply", note: "Responding")],
                                      repository: RepositorySnapshot(repository: try! RepositoryID("octocat/Hello-World"), branch: "master",
                                                                     commit: "7fd1a60b01f91b314f59955a4e4d4e80d8edf11d",
                                                                     tree: String(repeating: "b", count: 40)))
                first.updatedAt = Date(timeIntervalSince1970: 1000)
                var archive = SavedTasks(task: first)
                archive.tasks.append(SavedTask(title: "Plan a small change", automaticTitle: false,
                                               messages: [ChatMessage(role: "user", text: "Plan a small change")]))
                try? archive.write(to: self.transcript)
                try? FileManager.default.removeItem(at: Self.projectsURL(beside: self.transcript))
            }
        }
        #endif
        workspaceDirectory = TaskWorkspaceStore.directory(beside: self.transcript)
        #if DEBUG && targetEnvironment(simulator)
        if ConnectorUITestTransport.configuration() != nil {
            // Recorded UI runs start with no connectors and leave the real list alone.
            connectorsURL = FileManager.default.temporaryDirectory.appendingPathComponent("recorded-connectors.json")
            try? FileManager.default.removeItem(at: connectorsURL)
        } else {
            connectorsURL = MCPConnectorStore.defaultURL(beside: self.transcript)
        }
        #else
        connectorsURL = MCPConnectorStore.defaultURL(beside: self.transcript)
        #endif
        connectors = MCPConnectorStore.load(from: connectorsURL)
        archiveWriter = ArchiveWriter(destination: self.transcript)
        if let savedInstructions = try? String(contentsOf: self.customInstructionsURL, encoding: .utf8) {
            customInstructions = CustomInstructions.sanitize(savedInstructions)
        }
        if let data = try? Data(contentsOf: self.memoryURL) { memory = UserMemory.load(data) }
        if let data = try? Data(contentsOf: self.shortcutsURL), let saved = try? JSONDecoder().decode([String].self, from: data) {
            allowedShortcuts = Array(saved.prefix(ShortcutRun.maxShortcuts))
        }
        if let data = try? Data(contentsOf: self.projectsURL), let saved = try? JSONDecoder().decode([ChatProject].self, from: data) {
            projects = saved
        }
        do {
            let archive = FileManager.default.fileExists(atPath: self.transcript.path)
                ? try SavedTasks.load(Data(contentsOf: self.transcript)) : SavedTasks()
            activate(archive)
        } catch {
            storageUnreadable = true
            self.error = "Saved tasks could not be opened. They have been kept unchanged. Open the menu to reset safely."
        }
        #if DEBUG && targetEnvironment(simulator)
        // Recorded approval visual only: no generator, key or network operation.
        if ProcessInfo.processInfo.arguments.contains("--web-search-approval-fixture") {
            pendingWebSearch = SearchApproval(query: "Turku museum opening hours · recorded UI fixture")
        }
        #endif
    }

    @discardableResult
    func attach(_ snapshot: RepositorySnapshot) -> Bool {
        guard !running else { return false }
        guard !unreadable else { error = RepositoryAgentError.storage.localizedDescription; return false }
        guard messages.isEmpty || repository == snapshot else { error = RepositoryAgentError.binding.localizedDescription; return false }
        if repository != snapshot { resetDirector() }
        repository = snapshot; error = nil
        return save()
    }

    @discardableResult
    func setDirectorMode(_ enabled: Bool) -> Bool {
        guard !running, !unreadable, !enabled || repository != nil else { return false }
        guard directorMode != enabled else { return true }
        // Save the setting before changing the visible mode. A failed write
        // must not leave a UI choice that will disappear on relaunch.
        guard save(), let index = tasks.firstIndex(where: { $0.id == activeTaskID }) else { return false }
        var archive = currentArchive()
        archive.tasks[index].editProposalsEnabled = enabled
        return commit(archive)
    }

    private static func excludeFromBackup(_ url: URL) {
        var file = url
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    /// Beside the saved chats and named after them, so UI fixtures keep their own memory.
    private var memoryURL: URL {
        transcript.deletingLastPathComponent().appendingPathComponent(transcript.deletingPathExtension().lastPathComponent + "-memory.json")
    }
    private func saveMemory(_ next: UserMemory) -> Bool {
        do {
            try FileManager.default.createDirectory(at: memoryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: memoryURL, options: [.atomic, .completeFileProtection])
            Self.excludeFromBackup(memoryURL)
            memory = next
            return true
        } catch {
            self.error = "Memory could not be saved on this device."
            return false
        }
    }
    @discardableResult
    func setMemoryEnabled(_ enabled: Bool) -> Bool {
        guard !running else { return false }
        var next = memory; next.enabled = enabled
        return saveMemory(next)
    }
    /// Manually adds a fact to memory from Customize. Returns a message when refused.
    func rememberFact(_ raw: String) -> String? {
        guard !running else { return "Wait for the current reply to finish." }
        var next = memory
        do {
            try next.add(raw)
            return saveMemory(next) ? nil : error
        } catch {
            return error.localizedDescription
        }
    }
    @discardableResult
    func forget(_ id: UUID) -> Bool {
        guard !running else { return false }
        var next = memory; next.remove(id)
        return saveMemory(next)
    }
    @discardableResult
    func forgetAll() -> Bool {
        guard !running else { return false }
        return saveMemory(UserMemory(enabled: memory.enabled))
    }
    private var shortcutsURL: URL {
        transcript.deletingLastPathComponent().appendingPathComponent(transcript.deletingPathExtension().lastPathComponent + "-shortcuts.json")
    }
    private func saveShortcuts(_ next: [String]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: shortcutsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: shortcutsURL, options: [.atomic, .completeFileProtection])
            Self.excludeFromBackup(shortcutsURL)
            allowedShortcuts = next
            return true
        } catch {
            self.error = "The shortcut list could not be saved on this device."
            return false
        }
    }
    /// Adds a shortcut Keel may run. Returns a message for the user when the name is refused.
    func allowShortcut(_ name: String) -> String? {
        guard !running else { return "Wait for the current reply to finish." }
        do { return saveShortcuts(try ShortcutRun.adding(name, to: allowedShortcuts)) ? nil : error }
        catch { return error.localizedDescription }
    }
    @discardableResult
    func removeShortcut(_ name: String) -> Bool {
        guard !running else { return false }
        return saveShortcuts(allowedShortcuts.filter { $0 != name })
    }

    /// Memory applies to plain chats, not apps or repositories.
    private var memoryActive: Bool { memory.enabled && repository == nil && activeApp == nil }

    private var customInstructionsURL: URL {
        transcript.deletingLastPathComponent().appendingPathComponent("custom-instructions.txt")
    }

    /// Whether the chat on screen can switch between Chat and Work.
    var canSwitchMode: Bool { repository == nil && activeApp == nil }
    /// The mode a new plain chat starts in: the one the user last chose,
    /// kept next to the saved chats so tests and fixtures stay separate.
    private var lastModeURL: URL { transcript.deletingLastPathComponent().appendingPathComponent("chat-mode.txt") }
    private var lastMode: ChatMode? {
        (try? String(contentsOf: lastModeURL, encoding: .utf8)).flatMap { ChatMode(rawValue: $0) }
    }

    @discardableResult
    func setChatMode(_ mode: ChatMode) -> Bool {
        guard !running, !unreadable, canSwitchMode else { return false }
        guard chatMode != mode else { return true }
        guard save(), let index = tasks.firstIndex(where: { $0.id == activeTaskID }) else { return false }
        var archive = currentArchive()
        archive.tasks[index].mode = mode
        guard commit(archive) else { return false }
        try? Data(mode.rawValue.utf8).write(to: lastModeURL, options: [.atomic, .completeFileProtection])
        Self.excludeFromBackup(lastModeURL)
        return true
    }

    @discardableResult
    func setThinkingEnabled(_ enabled: Bool) -> Bool {
        guard !running, !unreadable else { return false }
        guard thinkingEnabled != enabled else { return true }
        guard save(), let index = tasks.firstIndex(where: { $0.id == activeTaskID }) else { return false }
        var archive = currentArchive()
        archive.tasks[index].thinkingEnabled = enabled
        return commit(archive)
    }

    @discardableResult
    func saveCustomInstructions(_ text: String) -> Bool {
        guard !running, !unreadable else { return false }
        let sanitized = CustomInstructions.sanitize(text)
        do {
            try FileManager.default.createDirectory(at: customInstructionsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if sanitized.isEmpty {
                try? FileManager.default.removeItem(at: customInstructionsURL)
            } else {
                try Data(sanitized.utf8).write(to: customInstructionsURL, options: [.atomic, .completeFileProtection])
                Self.excludeFromBackup(customInstructionsURL)
            }
            customInstructions = sanitized
            error = nil
            return true
        } catch {
            self.error = "Your standing instructions could not be saved on this device."
            return false
        }
    }

    @discardableResult
    func setConnectorEnabled(_ serverID: String, enabled: Bool) -> Bool {
        guard !running, !unreadable, connectors.contains(where: { $0.id == serverID }) else { return false }
        var next = enabledConnectorIDs.filter { $0 != serverID }
        if enabled { next.append(serverID) }
        guard next != enabledConnectorIDs else { return true }
        let previous = enabledConnectorIDs
        enabledConnectorIDs = next
        guard save() else {
            enabledConnectorIDs = previous
            return false
        }
        return true
    }

    func isConnectorEnabled(_ serverID: String) -> Bool {
        enabledConnectorIDs.contains(serverID)
    }

    @discardableResult
    func saveConnector(_ server: MCPConnector.Server, token: String? = nil) throws -> MCPConnector.Server {
        let slug = try MCPConnector.slug(for: server.id.isEmpty ? server.name : server.id)
        let url = try MCPConnector.validateEndpoint(server.endpoint)
        var list = connectors
        let saved = MCPConnector.Server(id: slug, name: server.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                        endpoint: url.absoluteString,
                                        tools: Array(server.tools.prefix(MCPConnector.maxToolsPerConnector)),
                                        available: server.available, trusted: server.trusted)
        if let existingIndex = list.firstIndex(where: { $0.id == slug }) {
            list[existingIndex] = saved
        } else {
            guard list.count < MCPConnector.maxConnectors else { throw MCPConnector.Problem.limitReached }
            list.append(saved)
        }
        if let token {
            try MCPConnectorCredential.save(token, serverID: slug)
        }
        try MCPConnectorStore.save(list, to: connectorsURL)
        connectors = list
        return saved
    }

    func removeConnector(_ serverID: String) throws {
        let list = connectors.filter { $0.id != serverID }
        try MCPConnectorStore.save(list, to: connectorsURL)
        try? MCPConnectorCredential.remove(serverID: serverID)
        Task { await connectorClient.forget(serverID) }
        connectors = list
        if enabledConnectorIDs.contains(serverID) {
            enabledConnectorIDs.removeAll { $0 == serverID }
            _ = save()
        }
    }

    /// Adds a service and switches it on for this chat. Keel greets the
    /// service, and if it asks for an account, opens the service's own sign-in
    /// page in `browser`; the user never handles a token. `token` is only for a
    /// custom connector whose owner hands out access tokens.
    @discardableResult
    func connect(id: String? = nil, name: String, endpoint: String, token: String = "",
                 preferred: [String] = [], browser: ConnectorBrowser) async throws -> MCPConnector.Server {
        let slug = try MCPConnector.slug(for: id ?? name)
        let url = try MCPConnector.validateEndpoint(endpoint)
        let pasted = try MCPConnector.validateToken(token)
        let existing = connectors.first(where: { $0.id == slug })
        guard existing != nil || connectors.count < MCPConnector.maxConnectors else { throw MCPConnector.Problem.limitReached }
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pasted.isEmpty {
            try MCPConnectorCredential.remove(serverID: slug)
            try MCPConnectorCredential.save(pasted, serverID: slug)
        }
        await connectorClient.forget(slug)
        var found: MCPConnector.Server
        do {
            do {
                found = try await connectorClient.discover(id: slug, name: label, endpoint: url, preferred: preferred)
            } catch let needed as MCPConnectorClient.SignInRequired {
                // A pasted token the service refuses is wrong; do not sign in over it.
                guard pasted.isEmpty else { throw MCPConnector.Problem.unauthorized }
                let plan = try await connectorClient.planSignIn(endpoint: url, challenge: needed.challenge)
                let challenge = try ConnectorSignInChallenge()
                let page = try MCPConnectorAuth.authorizeURL(plan.metadata, clientID: plan.clientID, state: challenge.state,
                                                             challenge: challenge.challenge, scopes: plan.scopes, resource: plan.resource)
                let returned = try await browser.authorize(page)
                let code = try MCPConnectorAuth.code(from: returned, state: challenge.state)
                try await connectorClient.finishSignIn(id: slug, plan: plan, code: code, verifier: challenge.verifier)
                do {
                    found = try await connectorClient.discover(id: slug, name: label, endpoint: url, preferred: preferred)
                } catch is MCPConnectorClient.SignInRequired { throw MCPConnector.Problem.unauthorized }
            }
        } catch {
            // Nothing half-connected is left behind.
            if existing == nil { try? MCPConnectorCredential.remove(serverID: slug) }
            throw error
        }
        found.trusted = existing?.trusted
        let saved = try saveConnector(found)
        setConnectorEnabled(saved.id, enabled: true)
        return saved
    }

    /// Chooses which of a connector's tools the model is offered (up to five).
    func setConnectorTools(_ serverID: String, remoteNames: [String]) throws {
        guard !running, var server = connectors.first(where: { $0.id == serverID }) else { return }
        let pool = server.available ?? server.tools
        let chosen = pool.filter { remoteNames.contains($0.remoteName) }
        guard !chosen.isEmpty, chosen.count <= MCPConnector.maxToolsPerConnector else { return }
        server.available = pool
        server.tools = chosen
        try saveConnector(server)
    }

    /// Lets a tool run without asking each time, or takes that back.
    func setConnectorToolTrusted(_ serverID: String, remoteName: String, trusted: Bool) throws {
        guard var server = connectors.first(where: { $0.id == serverID }) else { return }
        var names = (server.trusted ?? []).filter { $0 != remoteName }
        if trusted { names.append(remoteName) }
        server.trusted = names.isEmpty ? nil : names
        try saveConnector(server)
    }

    /// The connected account's repositories, most recently changed first.
    private static let connectedRepositories: @Sendable () async throws -> [GitHubTools.Repository] = {
        let token: String
        if let stored = try GitHubCredential.oauthSession() {
            token = try await GitHubOAuthStore.shared.token(for: stored.user.id)
        } else {
            token = try GitHubCredential.load()
        }
        guard !token.isEmpty else { throw GitHubConnectionError.expired }
        return try await GitHubAccountAPI().repositories(token: token, page: 1).map {
            GitHubTools.Repository(fullName: $0.full_name, isPrivate: $0.private, defaultBranch: $0.default_branch)
        }
    }

    func send(_ text: String, model: LocalModel, path: URL) {
        send(text, attachments: [], model: model, path: path)
    }

    func quickArithmeticAnswer(_ text: String, attachments: [Attachment]) -> String? {
        guard repository == nil, activeApp == nil, activeProject == nil, attachments.isEmpty else { return nil }
        return QuickArithmetic.answer(text)
    }

    func liveVisualCard(_ text: String, attachments: [Attachment], now: Date = Date(), timeZone: TimeZone = .current) -> LiveVisualCard? {
        guard repository == nil, activeApp == nil, activeProject == nil, attachments.isEmpty else { return nil }
        return LiveVisualCard.parse(text, now: now, localTimeZone: timeZone)
    }

    /// Only answer from the current scan, or the latest single attachment
    /// on a follow-up. Never combine rooms or reach across chats.
    func roomRequest(_ text: String, attachments: [Attachment]) -> (RoomMeasurements.Intent, Attachment, RoomMeasurements)? {
        guard repository == nil, activeApp == nil, activeProject == nil,
              let intent = RoomMeasurements.intent(text) else { return nil }
        let files: [Attachment]
        if attachments.isEmpty {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let previous = messages.last(where: { $0.role == "user" && $0.attachments?.isEmpty == false }),
                  let scans = previous.attachments else { return nil }
            if text.localizedCaseInsensitiveContains("drag it"),
               messages.last(where: { $0.role == "user" })?.id != previous.id,
               messages.last?.roomPlanID != scans.first?.id { return nil }
            files = scans
        } else {
            files = attachments
        }
        guard files.count == 1, let file = files.first, let room = RoomMeasurements.read(file) else { return nil }
        return (intent, file, room)
    }

    private func answerRoom(_ text: String, attachments: [Attachment], intent: RoomMeasurements.Intent,
                            file: Attachment, room: RoomMeasurements) -> Bool {
        error = nil
        let previousCount = messages.count
        messages.append(ChatMessage(role: "user", text: text, attachments: attachments.isEmpty ? nil : attachments))
        let action = room.elements.contains { $0.previewDesign != nil }
            ? "Drag furniture to try a layout. Your scan stays unchanged."
            : "Open the plan to see the measured positions."
        var answer = ChatMessage(role: "assistant", text: intent == .summary ? room.summary + "\n\n" + action : action,
                                 note: "From your room scan")
        if intent == .html && chatMode == .work {
            if messages.compactMap(\.edit).count >= 16 {
                answer.text = "This chat already has the maximum 16 saved file edits. You can still open the interactive plan here, or start a new chat to save another HTML file."
            } else {
                let path = "Floor plan-\(UUID().uuidString.prefix(8)).html"
                if let proposal = try? ProposedFileEdit(snapshot: .localFiles, path: path,
                    originalBlobSHA: ProposedFileEdit.emptyBlobSHA, before: "", oldText: "", newText: room.planHTML, kind: .create) {
                    let record = TaskFileEdit(proposal: proposal)
                    messages.append(ChatMessage(role: "tool", text: record.observation, note: "Draft",
                                                activity: "Created on this device", edit: record))
                } else {
                    answer.text = "This scan is too large for a separate HTML file. You can still open the interactive plan here."
                }
            }
        } else if intent == .html {
            answer.text = "Here's the interactive plan. Enable file creation to make a separate HTML file."
        }
        if messages.last?.role != "tool" {
            answer.roomPlanID = file.id
            messages.append(answer)
        }
        if save() { return true }
        messages.removeLast(messages.count - previousCount)
        return false
    }

    @discardableResult
    func send(_ text: String, attachments: [Attachment] = [], model: LocalModel, path: URL, ready: Bool = true) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // One question can wait for the first model; anything after it would leave it unanswered.
        guard !running, !waitingForModel, (!text.isEmpty || !attachments.isEmpty) else { return false }
        guard !unreadable else { error = RepositoryAgentError.storage.localizedDescription; return false }
        if ready, attachments.isEmpty, canContinueReply, PartialReply.isContinuationPrompt(text) {
            continueReply(model: model, path: path)
            return error == nil
        }
        if let (intent, file, room) = roomRequest(text, attachments: attachments) {
            return answerRoom(text, attachments: attachments, intent: intent, file: file, room: room)
        }
        if messages.isEmpty, chatMode == .work, activeApp == nil, activeProject == nil, repository == nil,
           attachments.isEmpty, let page = QuickPage.parse(text),
           let proposal = try? ProposedFileEdit(snapshot: .localFiles, path: page.path,
                originalBlobSHA: ProposedFileEdit.emptyBlobSHA, before: "", oldText: "", newText: page.html, kind: .create) {
            let record = TaskFileEdit(proposal: proposal)
            error = nil
            messages.append(ChatMessage(role: "user", text: text))
            messages.append(ChatMessage(role: "tool", text: record.observation, note: "Draft",
                                        activity: "Created on this device", edit: record))
            if save() { return true }
            messages.removeLast(2)
            return false
        }
        if let card = liveVisualCard(text, attachments: attachments) {
            error = nil
            messages.append(ChatMessage(role: "user", text: text))
            messages.append(ChatMessage(role: "assistant", text: card.answerText, note: card.note, visualCard: card))
            if save() { return true }
            messages.removeLast(2)
            return false
        }
        if let answer = quickArithmeticAnswer(text, attachments: attachments) {
            error = nil
            messages.append(ChatMessage(role: "user", text: text))
            messages.append(ChatMessage(role: "assistant", text: answer, note: "Calculated on this device"))
            if save() { return true }
            messages.removeLast(2)
            return false
        }
        let photos = (messages.flatMap { $0.attachments ?? [] } + attachments).compactMap(\.imageID)
        guard photos.isEmpty || (ready && model.visionFile != nil) else { error = LocalModelError.vision.localizedDescription; return false }
        guard photos.count <= AttachmentLimits.maxImages else {
            error = "Use up to three photos per chat. Start a new chat to work with more photos."; return false
        }
        let contextSize = effectiveContextSize(for: model)
        guard text.utf8.count <= MessageLimit.bytes(contextSize: contextSize) else {
            error = MessageLimit.refusal(contextSize: contextSize); return false
        }
        error = nil
        // A new message moves on: only the last reply can be continued.
        for index in messages.indices where messages[index].resume != nil { messages[index].resume = nil }
        var question = ChatMessage(role: "user", text: text, attachments: attachments.isEmpty ? nil : attachments)
        if !ready { question.waiting = true }
        messages.append(question)
        guard save() else {
            if !ready { messages.removeLast() }
            return false
        }
        if ready { run(model: model, path: path) }
        return true
    }

    /// True when this chat ends in a question sent before a model was ready.
    var waitingForModel: Bool { messages.last?.waiting == true }

    /// Answers the question that was waiting for a model. The caller checks
    /// that the model is installed and the app is on screen.
    @discardableResult
    func answerWaiting(model: LocalModel, path: URL) -> Bool {
        guard waitingForModel, !running, !unreadable else { return false }
        let photos = messages.flatMap { $0.attachments ?? [] }.compactMap(\.imageID)
        guard photos.isEmpty || model.visionFile != nil else { error = LocalModelError.vision.localizedDescription; return false }
        error = nil
        messages[messages.count - 1].waiting = nil
        guard save() else { messages[messages.count - 1].waiting = true; return false }
        run(model: model, path: path)
        return true
    }

    /// The latest message the user wrote, when it can be edited or answered
    /// again: a plain chat at rest, with nothing after it already saved to the
    /// chat's files. Undoing a saved file is a separate decision.
    private var redoableQuestion: Int? {
        guard !running, !unreadable, repository == nil,
              let index = messages.lastIndex(where: { $0.role == "user" }),
              !messages[index...].contains(where: { $0.edit?.decision == .applied }) else { return nil }
        return index
    }
    var editableMessageID: UUID? { redoableQuestion.map { messages[$0].id } }

    /// The reply that offers Try again. Answers worked out without a model
    /// would come out the same, so they do not.
    var retryableReplyID: UUID? {
        guard let question = redoableQuestion,
              let reply = messages[question...].last(where: { $0.role == "assistant" && $0.isToolCall != true }),
              reply.visualCard == nil,
              !["Calculated on this device", "From your room scan"].contains(reply.note ?? "") else { return nil }
        return reply.id
    }

    /// True when trying again would drop something Keel made after the question.
    var redoDropsResults: Bool {
        guard let question = redoableQuestion else { return false }
        return messages[question...].contains { $0.edit?.decision == .pending || $0.image != nil || $0.video != nil }
    }

    /// Drops the latest reply, with its steps, and answers the same message again.
    @discardableResult
    func retryReply(model: LocalModel, path: URL) -> Bool {
        guard retryableReplyID != nil, let question = redoableQuestion else { return false }
        let photos = messages.flatMap { $0.attachments ?? [] }.compactMap(\.imageID)
        guard photos.isEmpty || model.visionFile != nil else { error = LocalModelError.vision.localizedDescription; return false }
        let original = messages
        error = nil
        messages.removeSubrange((question + 1)...)
        guard save() else { messages = original; return false }
        // Links the dropped steps found are no longer part of this chat.
        searchLinks = []
        run(model: model, path: path)
        return true
    }

    /// Sends a changed version of the latest message in its place. The old
    /// message and its reply stay until the new one is accepted.
    @discardableResult
    func resend(_ id: UUID, text: String, attachments: [Attachment], model: LocalModel, path: URL, ready: Bool = true) -> Bool {
        guard let question = redoableQuestion, messages[question].id == id else { return false }
        let original = messages
        messages.removeSubrange(question...)
        guard send(text, attachments: attachments, model: model, path: path, ready: ready) else {
            messages = original
            return false
        }
        searchLinks = []
        discardPendingMedia(original[question...].flatMap { $0.attachments ?? [] })
        return true
    }

    /// True when the last turn ended with a complete answer: not stopped, cut or failed.
    var lastReplyFinished: Bool {
        guard error == nil, let last = messages.last, last.role == "assistant", last.isToolCall != true,
              !last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return !canContinueReply && last.note?.hasPrefix("Interrupted") != true
    }

    /// True when the latest reply stopped mid-way (e.g. hit the reply limit,
    /// paused in background, stopped by the user, or interrupted) and can be
    /// resumed with one tap via assistant-prefix continuation.
    var canContinueReply: Bool {
        guard !running, !unreadable, let last = messages.last else { return false }
        if unfinishedDraftReply != nil { return true }
        if last.role == "assistant" {
            return last.note == "Stopped" || last.note == "Interrupted"
                || last.note == "Stopped · partial reply" || last.note == "Interrupted · partial reply"
                || last.resume != nil
                || last.note?.contains("reply limit reached") == true
        }
        if last.role == "tool" {
            return last.note == "Stopped"
        }
        return false
    }

    /// Short status line shown next to the Continue button above the composer.
    var continueReplyBannerText: String {
        if messages.last?.note?.contains("reply limit reached") == true {
            return "Reply reached its length limit."
        }
        return "Reply paused."
    }

    /// The cut reply before an unfinished draft at the end of the chat.
    private var unfinishedDraftReply: ChatMessage? {
        guard let draft = messages.last?.edit, draft.unfinished == true, draft.decision != .discarded,
              let reply = messages.dropLast().last, reply.resume != nil else { return nil }
        return reply
    }

    var memoryFailureModelID: String? {
        canContinueReply ? (unfinishedDraftReply ?? messages.last)?.memoryFailureModelID : nil
    }

    /// Resumes a cut, paused, or interrupted reply cleanly: uses true
    /// assistant-prefix continuation for local models (preserving KV cache and
    /// continuing from the exact character with no synthetic user bubble), drops
    /// an empty placeholder or aborted tool row, and falls back to a follow-up
    /// message only for Apple's system model which does not accept raw prefixes.
    func continueReply(model: LocalModel, path: URL) {
        guard canContinueReply else { return }
        let photos = messages.flatMap { $0.attachments ?? [] }.compactMap(\.imageID)
        guard photos.isEmpty || model.visionFile != nil else { error = LocalModelError.vision.localizedDescription; return }
        error = nil
        if let reply = unfinishedDraftReply ?? messages.last, !model.isSystem {
            let partial: PartialReply?
            if let saved = reply.resume,
               saved.family == model.family.rawValue || (!saved.containsToolMarkup && saved.includesThinking != true) {
                partial = saved
            } else if let saved = reply.resume, !saved.containsToolMarkup {
                let visible = String(saved.visiblePortion)
                partial = PartialReply(output: visible, family: model.family, thinking: false)
            } else if reply.resume == nil, reply.role == "assistant",
                      !reply.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                partial = PartialReply(output: reply.text, family: model.family, thinking: false)
            } else {
                partial = nil
            }
            if let partial {
                // Go on from the exact character it stopped at. The finished file
                // replaces the unfinished draft, unless the user already saved that.
                let draft = messages.last?.edit
                messages.removeAll { $0.id == reply.id || ($0.edit != nil && $0.edit?.id == draft?.id && draft?.decision == .pending) }
                guard save() else { return }
                run(model: model, path: path, resuming: partial)
                return
            }
        }
        if let last = messages.last {
            if last.role == "assistant", last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages.removeLast()
            } else if last.role == "tool", last.note == "Stopped" {
                messages.removeLast()
            } else if last.role == "assistant" {
                messages[messages.count - 1].note = "Partial reply"
                messages.append(ChatMessage(role: "user", text: "Continue from where you stopped."))
            }
        }
        guard save() else { return }
        run(model: model, path: path)
    }

    /// Lets the model answer the chat as it stands. Runs again by itself when
    /// the model opened a repository, because that changes the chat's tools.
    private func run(model: LocalModel, path: URL, keepContinued: Bool = false, resuming: PartialReply? = nil) {
        stoppedForLowMemory = false
        let photos = messages.flatMap { $0.attachments ?? [] }.compactMap(\.imageID)
        running = true; phase = "Loading model and reading your message…"
        // Asked for with the tap that sends the message, as iOS requires. When
        // `github_open` restarts `run` in repository mode, keep the active
        // background task alive instead of finishing it mid-background.
        if !keepContinued || replyWork == nil {
            replyWork?.finish(success: false); replyPieces = 0
            replyWork = startContinued(.reply, "Keel is working", phase) { [weak self] in
                // iOS or the user ended it from the Lock Screen or Dynamic Island.
                guard let self, self.scenePhase == .background else { return }
                self.leaveForeground(why: "iOS ended this reply's background time.")
            }
        } else {
            reportReplyProgress()
        }
        let flag = InferenceCancellation(); cancellation = flag
        operation = Task {
            let started = Date()
            var activeReply: UUID?
            // The step being written, kept if it is cut or stopped (`PartialReply`).
            var rawOutput = ""
            var rawThinking = false
            var draftFiles: TaskWorkspace?
            var titleQuestion: String?
            let turnTaskID = activeTaskID
            var openedRepository = false
            // A reply being read aloud may hold a voice model; the chat model needs the room.
            await NaturalSpeechOutput.release()
            do {
                let director: DirectorSession?
                let tools: RepositoryTools?
                var opened: TaskWorkspace?
                if let repository {
                    let client = try repositoryClient(repository.repository)
                    // The task's own copy of the repository gives search across
                    // every file. If it cannot be prepared (very large repository,
                    // no connection), the tools below still read GitHub one file
                    // at a time, as before.
                    phase = String(localized: "Preparing the repository on your \(KeelDevice.name)…")
                    do {
                        opened = try await TaskWorkspaceStore.open(task: activeTaskID, snapshot: repository, client: client,
                                                                   edits: TaskFileEdit.applied(in: messages), in: workspaceDirectory)
                        for message in messages {
                            if let msgAttachments = message.attachments {
                                for attachment in msgAttachments {
                                    try? opened?.ingestAttachment(attachment)
                                }
                            }
                        }
                    } catch {
                        if Task.isCancelled || error is CancellationError { throw CancellationError() }
                    }
                    if directorMode {
                        // A cached session carries edits, branch and credentials.
                        // Never reuse it outside this exact task and pinned snapshot,
                        // even if a future navigation path forgets to reset it.
                        let binding = DirectorBinding(taskID: activeTaskID, snapshot: repository)
                        if directorBinding != binding {
                            directorSession = nil
                            directorBinding = binding
                        }
                        let session = directorSession ?? DirectorSession(client: client, snapshot: repository, appliedEdits: TaskFileEdit.applied(in: messages))
                        directorSession = session
                        director = session
                        tools = nil
                    } else {
                        director = nil
                        var repositoryTools = RepositoryTools(client: client, snapshot: repository, appliedEdits: TaskFileEdit.applied(in: messages))
                        repositoryTools.readBytes = ReadBudget.bytes(contextSize: effectiveContextSize(for: model))
                        tools = repositoryTools
                    }
                } else {
                    director = nil
                    tools = nil
                    // No repository: the chat's own files, with the same tools.
                    // If they cannot be opened, the chat still answers without tools.
                    phase = "Opening this chat's files…"
                    do {
                        let attachments = messages.flatMap { $0.attachments ?? [] }
                        let applied = TaskFileEdit.applied(in: messages)
                        // Always the in-memory draft (applied + pending proposals),
                        // never the saved workspace: every tool in the turn —
                        // shell, read_file, search_repo, propose_edit — must see
                        // the same merged files. A proposal made mid-turn is
                        // applied to this overlay below, so the next tool call
                        // sees it; the saved workspace changes only when the
                        // user applies the proposal.
                        opened = try await TaskWorkspaceStore.openLocalDraft(
                            attachments: attachments, applied: applied, pending: localDraftEdits, project: activeProject
                        ).workspace
                    } catch {
                        if Task.isCancelled || error is CancellationError { throw CancellationError() }
                    }
                }
                let files = opened
                // What proposals are made against: the repository in director
                // mode, or the chat's own files when there is no repository.
                let editSnapshot: RepositorySnapshot? = director?.snapshot ?? (repository == nil && files != nil ? .localFiles : nil)
                let agentic = tools != nil || editSnapshot != nil
                // Outbound-call guard (`TurnTaint`): private data alone makes read-only
                // connector calls ask unless the user chose "Always allow"; private data
                // plus outside text makes every call that could carry it out ask, every
                // time. Earlier results stay in the context, so their taint carries over.
                let privateContextTainted = messages.contains { !($0.attachments ?? []).isEmpty }
                    || (activeProject?.files.isEmpty == false)
                var turnTaint = TurnTaint.initial(history: messages.map(\.taint),
                                                  privatePrompt: privateContextTainted || (memoryActive && !memory.facts.isEmpty))
                // Chat mode applies to the chat's own files only: apps and
                // repositories are always Work.
                let mode: ChatMode = repository == nil ? chatMode : .work
                if repository == nil, mode == .work, activeApp.map({ $0.tools.contains("create_file") }) ?? true { draftFiles = files }
                let actualHasFiles = !photos.isEmpty || privateContextTainted
                    || (try? files?.list("").isEmpty) != true
                let actualHasLink = WebAddress.containsAddress(
                    in: messages.filter { $0.role == "user" }.map(\.text))
                let hasChatFiles = mode == .work || actualHasFiles
                let hasChatLink = mode == .work || actualHasLink
                // A sub-2 GB model's steps are capped at 1,024 tokens plus the
                // thinking budget; a step may grow to the mode's limit only to
                // finish a tool call it started (see StepBudget).
                let stepBudget = StepBudget(modeReplyTokens: mode.replyTokens(writing: editSnapshot != nil),
                                            smallModel: StepBudget.isSmallModel(bytes: model.bytes),
                                            thinking: thinkingEnabled && model.family.supportsThinking,
                                            contextTokens: Int(effectiveContextSize(for: model)))
                let replyLimit = stepBudget.replyLimit
                // No hard cap: at each check-in the user decides whether it keeps going.
                let checkIn = mode.toolCheckIn
                var toolBudget = checkIn
                let map = repository == nil ? nil : files?.repoMap()
                let activeContextSize = effectiveContextSize(for: model)
                let initialQuery = messages.last(where: { $0.role == "user" })?.text ?? ""
                // Check every user message in the chat for on-demand tool cues so a follow-up
                // turn like "Turku, Finland i meant" never drops a tool enabled on Turn 1
                // or mutates the system prompt (which would invalidate the KV prefix cache).
                let chatUserText = messages.filter { $0.role == "user" }.map(\.text).joined(separator: "\n")
                let solidAdvice = Release12Features.roomPlanAnd3D && activeApp == nil && mode == .work ? SolidDesign.guidance(for: initialQuery) : ""
                let hasBraveKey = (try? searchKey().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) == false
                let localWebSearch = activeApp == nil && (mode == .work || hasBraveKey || WebSearch.isMentioned(in: chatUserText))
                let localGithub = activeApp == nil && githubRepositories() != nil
                let localImage = mode == .work && (imageModel() != nil || AppleImageGenerator.isProgrammaticAvailable)
                // Short videos need the narration voice; the tool is Work-only.
                let localShortVideo = mode == .work && activeApp == nil && narration() != nil
                let localRecall = recallModel() != nil
                let localShortcuts = activeApp == nil ? allowedShortcuts : []
                let localCalendar = activeApp == nil && calendarToolsEnabled
                let localDateContext = (localCalendar || activeApp == .health) ? ToolRouter.dateContextLine() : nil
                let localContacts = activeApp == nil && contactsToolEnabled
                let localHealth = activeApp == .health
                // Only when the conversation mentions copied text, so other chats keep the short prompt.
                let localClipboard = activeApp == nil && ClipboardTool.isMentioned(in: chatUserText)
                let localCalculate = activeApp == nil && (mode == .work || CalculateTool.isMentioned(in: chatUserText))
                let localWeather = activeApp == nil && (mode == .work || WeatherTool.isMentioned(in: chatUserText))
                let localMaps = activeApp == nil && (mode == .work || MapsTool.isMentioned(in: chatUserText))
                let pageAdvice = solidAdvice.isEmpty && activeApp == nil && mode == .work ? InteractivePage.guidance(for: initialQuery) : solidAdvice
                let localRoutingPlan: ToolRoutingPlan?
                let firstDraft: String?
                var activatedToolNames = Set<String>()
                if editSnapshot != nil, repository == nil, activeApp == nil {
                    let allLocalTools = AgentPrompt.localCatalog(
                        app: nil, mode: mode, webSearch: localWebSearch, connectors: activeConnectors,
                        github: localGithub, memory: memoryActive, image: localImage, shortVideo: localShortVideo,
                        recall: localRecall, shortcuts: localShortcuts, calendar: localCalendar,
                        contacts: localContacts, clipboard: localClipboard, calculate: localCalculate, weather: localWeather, maps: localMaps, health: localHealth
                    )
                    firstDraft = messages.count == 1 && activeProject == nil && !privateContextTainted
                        && photos.isEmpty && (try? files?.list("").isEmpty) == true
                        ? InteractivePage.firstDraft(query: initialQuery, advice: pageAdvice, tools: allLocalTools) : nil
                    let budget = ToolRouter.activeBudget(
                        contextSize: activeContextSize,
                        isAppleSystemModel: model.isSystem,
                        isSmallModel: model.bytes > 0 && model.bytes < 1_800_000_000
                    )
                    let assistantToolTexts = messages.compactMap { msg -> String? in
                        guard msg.role == "assistant", msg.isToolCall == true else { return nil }
                        return msg.text
                    }
                    let connectorRoutes = MCPConnector.routeCandidates(for: activeConnectors)
                    let turnRouting = routingSession.planForTurn(
                        taskID: activeTaskID,
                        mode: mode,
                        modelID: model.id,
                        contextSize: activeContextSize,
                        availableToolLines: allLocalTools,
                        query: initialQuery,
                        budget: budget,
                        hasFiles: actualHasFiles,
                        hasLink: actualHasLink,
                        assistantToolTexts: assistantToolTexts,
                        routeCandidates: connectorRoutes
                    )
                    localRoutingPlan = turnRouting.plan
                    activatedToolNames = turnRouting.initialActivated
                } else {
                    localRoutingPlan = nil
                    firstDraft = nil
                }
                var toolCount = 0
                var readPaths = Set<String>()
                var turnTelemetry: InferenceTelemetry?
                // Keel harness: loop reminders, failure advice, and hard loop-stop for this request.
                let repeatGuard = RepeatGuard()
                let breaker = CircuitBreaker()
                var forcedStop: RepeatGuard.LoopStop? = nil
                // What the page check did this turn (see `checkedDraft`).
                var mendedPages = [String]()
                var pageRepairs = 0
                // Thinking for this turn's steps. When resuming a prefix that
                // started inside `<think>\n`, keep the prompt template aligned so
                // the KV cache matches verbatim. Turned off for the rest of the
                // turn if a step spends its whole budget thinking (see below).
                var stepThinking: Bool
                if let resuming {
                    stepThinking = (resuming.includesThinking == true) && model.family.supportsThinking
                } else {
                    stepThinking = thinkingEnabled && model.family.supportsThinking
                }
                // Continue: the first step starts from the exact prefix it stopped at.
                var pendingResume = resuming
                var resumeText = resuming?.text ?? ""
                // A summary of a text too long for one prompt: read all of it first.
                if resuming == nil, repository == nil, LongRead.isAsked(initialQuery), let target = longReadTarget() {
                    // Shown as a reply in progress, so a stopped read offers Continue.
                    let reading = ChatMessage(role: "assistant", text: "", note: "Responding")
                    messages.append(reading); activeReply = reading.id
                    guard save() else { throw RepositoryAgentError.saving }
                    try await readWhole(target, model: model, path: path, flag: flag)
                    messages.removeAll { $0.id == reading.id }; activeReply = nil
                }
                while true {
                    try Task.checkCancellation()
                    var history = messages.filter { !$0.text.isEmpty || ($0.attachments != nil && !$0.attachments!.isEmpty) }.map { msg -> ChatMessage in
                        var msg = msg
                        // A pasted page that does not parse: the model is told where.
                        if msg.role == "user", let finding = Self.pageFinding(msg) { msg.text += "\n\n" + finding }
                        guard let attachments = msg.attachments, !attachments.isEmpty else { return msg }
                        let formattedAttachments = AttachmentPromptFormatter.formatAll(attachments)
                        let combinedText = msg.text.isEmpty ? formattedAttachments : "\(msg.text)\n\n\(formattedAttachments)"
                        return ChatMessage(id: msg.id, role: msg.role, text: combinedText, note: msg.note,
                                           isToolCall: msg.isToolCall, activity: msg.activity, edit: msg.edit,
                                           attachments: msg.attachments)
                    }
                    if agentic {
                        let stepReserve = (pendingResume != nil && pendingResume?.isOpenThought != true) ? stepBudget.answerLimit : replyLimit
                        history = HarnessBridge.promptHistory(history, compaction: &compaction, contextSize: activeContextSize,
                                                              replyTokens: stepReserve + resumeText.utf8.count / 3, imageTokens: photos.count * 1024)
                    }
                    if let forcedStop {
                        history.append(ChatMessage(role: "tool", text: "[tool-loop-stopped] \(forcedStop.modelInstruction)"))
                    }
                    // One renderer for this turn's prompt, so the title question after
                    // the first reply is the same prompt plus one turn (see ChatTitle).
                    @MainActor func render(_ history: [ChatMessage]) -> String {
                        let languageInstruction = ReplyLanguage.instruction(
                            setting: replyLanguage,
                            appLanguageCode: Bundle.main.preferredLocalizations.first,
                            preferredLanguageCode: Locale.preferredLanguages.first
                        )
                        if director != nil, let repository {
                            let system = map.map { AgentPrompt.director(name: repository.repository.fullName, branch: repository.branch, map: $0) }
                                ?? DirectorSession.systemPrompt(snapshot: repository)
                            return LocalInference.prompt(history, system: system, model: model, customInstructions: customInstructions, languageInstruction: languageInstruction, thinking: stepThinking)
                        } else if let tools {
                            if let map {
                                return LocalInference.prompt(history, system: AgentPrompt.repository(
                                    name: tools.snapshot.repository.fullName, commit: tools.snapshot.commit, map: map), model: model, customInstructions: customInstructions, languageInstruction: languageInstruction, thinking: stepThinking)
                            } else {
                                return RepositoryTools.prompt(history, snapshot: tools.snapshot, model: model, customInstructions: customInstructions, languageInstruction: languageInstruction, thinking: stepThinking)
                            }
                        } else if editSnapshot != nil {
                            let local = firstDraft ?? (AgentPrompt.local(app: activeApp, mode: mode,
                                webSearch: localWebSearch,
                                connectors: activeConnectors, github: localGithub, memory: memoryActive,
                                image: localImage,
                                shortVideo: localShortVideo,
                                recall: localRecall,
                                shortcuts: localShortcuts,
                                calendar: localCalendar,
                                contacts: localContacts, clipboard: localClipboard, calculate: localCalculate, weather: localWeather, maps: localMaps, health: localHealth,
                                hasFiles: hasChatFiles, hasLink: hasChatLink,
                                routingPlan: localRoutingPlan,
                                currentDate: localDateContext) + pageAdvice)
                            let remembered = memoryActive ? memory.apply(to: local) : local
                            return LocalInference.prompt(history, system: activeProject?.apply(to: remembered) ?? remembered,
                                                           model: model, customInstructions: customInstructions, languageInstruction: languageInstruction, thinking: stepThinking)
                        } else if memoryActive || activeProject != nil {
                            let remembered = memoryActive ? memory.apply(to: LocalInference.plainSystem) : LocalInference.plainSystem
                            return LocalInference.prompt(history, system: activeProject?.apply(to: remembered) ?? remembered, model: model, customInstructions: customInstructions, languageInstruction: languageInstruction, thinking: stepThinking)
                        } else {
                            return LocalInference.prompt(history, model: model, customInstructions: customInstructions, languageInstruction: languageInstruction, thinking: stepThinking)
                        }
                    }
                    let prompt = render(history)
                    titleQuestion = nil
                    let activatedSchemaLines: [String] = localRoutingPlan.map { plan in
                        plan.allAvailableToolLines.filter { activatedToolNames.contains(AgentPrompt.toolName($0)) }
                    } ?? []
                    let activeResume = pendingResume
                    pendingResume = nil
                    let initialVisibleText: String = {
                        guard let activeResume, !activeResume.isOpenThought else { return "" }
                        let visible = String(activeResume.visiblePortion)
                        if activeResume.containsToolMarkup { return StepNote.narration(visible) }
                        return visible.trimmingCharacters(in: .whitespacesAndNewlines)
                    }()
                    let reply = ChatMessage(role: "assistant", text: initialVisibleText, note: "Responding")
                    messages.append(reply); activeReply = reply.id
                    guard save() else { throw RepositoryAgentError.saving }
                    phase = activeResume?.isOpenThought == true ? String(localized: "Thinking on your \(KeelDevice.name)…")
                        : activeResume != nil ? String(localized: "Continuing on your \(KeelDevice.name)…")
                        : toolCount == 0 ? "Loading model and reading your message…" : "Thinking with the tool results…"
                    var output = resumeText
                    let resumed = !resumeText.isEmpty
                    resumeText = ""
                    rawOutput = output; rawThinking = stepThinking
                    var tokenCount = 0
                    let runtime = generator
                    let imageData = try history.flatMap { $0.attachments ?? [] }.compactMap { try PhotoAttachment.load($0) }
                    // Stopping a looping reply or completed tool call ends only this step, not the turn.
                    let stepFlag = InferenceCancellation(parent: flag)
                    var loopGuard = RepetitionGuard()
                    var stopDetector = ToolCallStopDetector(maxCalls: ToolCallParser.maxCallsPerTurn, inThink: stepThinking)
                    if resumed { stopDetector.feed(output) }
                    var looped = false
                    var stoppedAtToolCall = false
                    let toolsActive = agentic && forcedStop == nil
                    // This step's limits; raised once if the cap cuts a tool call.
                    var limits = stepBudget
                    let resumingClosedAnswer = activeResume != nil && activeResume?.isOpenThought != true
                    // With Thinking on, a thought that runs past its dedicated budget
                    // is cut, closed with </think>, and the model goes on with its
                    // full answer budget in a second pass (see ThinkingBudget).
                    var thinkingBudget: ThinkingBudget? = nil
                    if !model.isSystem {
                        if activeResume?.isOpenThought == true {
                            let budgetTokens = limits.thinkingLimit > 0 ? limits.thinkingLimit : AgentPrompt.thinkingBudget(contextTokens: Int(activeContextSize))
                            thinkingBudget = ThinkingBudget(tokens: budgetTokens)
                        } else if stepThinking && !resumingClosedAnswer {
                            thinkingBudget = ThinkingBudget(tokens: max(AgentPrompt.spontaneousThinkingBudgetTokens, limits.thinkingLimit))
                        }
                    }
                    var passPrompt = prompt + output
                    var passLimit = replyLimit
                    if resumingClosedAnswer {
                        limits.useAnswerLimitOnly()
                        passLimit = limits.answerLimit
                    }
                    // Tokens written by earlier passes of this step.
                    var priorTokens = 0
                    // What this pass's prompt took in the context; 0 when the runtime does not say.
                    var passPromptTokens = 0
                    // The closed thought before this pass; the stop detector sees only this pass.
                    var passBase = ""
                    // The grammar knows only whole calls, so a resumed one goes without.
                    var passUseGrammar = toolsActive && !resumed
                    let throttler = StreamThrottler()
                    defer { throttler.cancel() }
                    passes: while true {
                        let passFlag = InferenceCancellation(parent: stepFlag)
                        let (stream, continuation) = AsyncThrowingStream<ChatEvent, Error>.makeStream()
                        let promptForPass = passPrompt, limitForPass = passLimit, useGrammarForPass = passUseGrammar
                        let keepCheckpointForPass = priorTokens > 0 || resumed
                        // Websites: which fields build_site needs, or whether it fits at all.
                        var grammarOptionsForPass = LocalChat.grammarOptions
                        if activeApp == .websites, let files {
                            grammarOptionsForPass = SiteKit.shape(grammarOptionsForPass, request: messages.last { $0.role == "user" }?.text ?? "", workspace: files)
                        }
                        let grammarOptions = grammarOptionsForPass
                        let producer = Task {
                            do {
                                var request = LocalGenerationRequest(path: path.path, prompt: promptForPass, limit: limitForPass,
                                    contextSize: activeContextSize, model: model,
                                    images: imageData,
                                    projectorPath: model.visionFile.map { path.deletingLastPathComponent().appendingPathComponent($0.fileName).path },
                                    grammar: useGrammarForPass ? ToolCallGrammar.make(prompt: prompt, family: model.family, extraTools: activatedSchemaLines, options: grammarOptions) : nil,
                                    extraToolSchemas: toolsActive ? activatedSchemaLines : [])
                                request.keepCheckpoint = keepCheckpointForPass
                                let count = try await runtime.generate(request, cancellation: passFlag,
                                                                       onPrefill: { done, total in
                                                                           continuation.yield(.prefill(done, total))
                                                                       }) {
                                    continuation.yield(.text($0))
                                }
                                continuation.yield(.generated(count)); continuation.finish()
                            } catch { continuation.finish(throwing: error) }
                        }
                        continuation.onTermination = { termination in
                            if case .cancelled = termination { passFlag.cancel(); producer.cancel() }
                        }
                        var cutThought = false
                        events: for try await event in stream {
                            switch event {
                            case .text(let chunk):
                                output += chunk
                                rawOutput = output
                                replyPieces += 1
                                if replyPieces % 24 == 0 { reportReplyProgress() }
                                if loopGuard.feed(chunk) {
                                    // If a model starts repeating itself inside an unclosed thought,
                                    // collapse and close the thought so it still writes a clean answer
                                    // instead of leaking raw thought text into the chat bubble.
                                    let inUnclosedThought = thinkingBudget != nil && !ThinkingBudget.closeTags.contains(where: { output.contains($0) })
                                    if inUnclosedThought {
                                        cutThought = true
                                        passFlag.cancel()
                                        output = RepetitionGuard.collapse(output, period: loopGuard.period)
                                        loopGuard = RepetitionGuard()
                                        throttler.cancel()
                                        break events
                                    }
                                    // Small fine-tunes can repeat one phrase until the reply
                                    // limit. Stop the step and keep a single copy.
                                    looped = true
                                    stepFlag.cancel()
                                    output = RepetitionGuard.collapse(output, period: loopGuard.period)
                                    throttler.cancel()
                                    break events
                                }
                                // Small models (e.g. LFM3 1.7B) can spontaneously open `<think>`
                                // even when Thinking is off; cap and close it tightly so it cannot
                                // leak into the chat bubble or exhaust the reply limit.
                                let leadingTrimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
                                let openSpontaneousThink = (leadingTrimmed.hasPrefix("<think>") || leadingTrimmed.hasPrefix("<thought>"))
                                    && !ThinkingBudget.closeTags.contains(where: { output.contains($0) })
                                if thinkingBudget == nil, !model.isSystem, openSpontaneousThink {
                                    thinkingBudget = ThinkingBudget(tokens: AgentPrompt.spontaneousThinkingBudgetTokens)
                                }
                                if var budget = thinkingBudget {
                                    let cut = budget.feed(chunk, output: output)
                                    thinkingBudget = budget
                                    if cut {
                                        cutThought = true
                                        passFlag.cancel()
                                        throttler.cancel()
                                        break events
                                    }
                                }
                                if toolsActive, !model.isSystem, stopDetector.feed(chunk) {
                                    // Stop immediately when tool calls finish (or trailing prose begins
                                    // after a closed call), saving battery and tokens on MLX/non-grammar runs.
                                    stoppedAtToolCall = true
                                    stepFlag.cancel()
                                    output = passBase + stopDetector.text
                                    throttler.cancel()
                                    break events
                                }
                                if openSpontaneousThink || (stepThinking && (!ThinkingBudget.closeTags.contains(where: { output.contains($0) }) || ToolCallText.afterThink(output).isEmpty)) {
                                    setPhase(String(localized: "Thinking on your \(KeelDevice.name)…"))
                                } else {
                                    let visible = ToolCallText.visibleReply(output)
                                    // Hold tool call markup out of the reply bubble. Plain answers
                                    // still stream; tool requests become activity rows.
                                    if !toolsActive || (!visible.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") && !visible.contains("<tool_call") && !visible.contains("<function") && !visible.contains("<|tool_call_start|>")) {
                                        setPhase("Writing on your \(KeelDevice.name)…")
                                        throttler.submit(visible) { [weak self] latest in
                                            guard let self else { return }
                                            self.update(reply.id) { $0.text = latest }
                                            if Date().timeIntervalSince(throttler.lastCheckpoint) >= 2 {
                                                self.saveCheckpoint()
                                                throttler.lastCheckpoint = Date()
                                            }
                                        }
                                    }
                                }
                            case .prefill(let done, let total):
                                let elapsed = Int(Date().timeIntervalSince(started))
                                if total > 1 {
                                    passPromptTokens = total
                                    contextMeter = ContextMeter(usedTokens: total, contextSize: Int(activeContextSize), thermal: Self.currentThermalLevel())
                                }
                                // MLX and Apple's model report no progress (0 of 1, then done):
                                // say what is happening instead of a counter that never moves.
                                setPhase(done >= total ? "Prompt ready · generating on your \(KeelDevice.name)…"
                                    : total <= 1 ? "Reading the conversation so far…"
                                    : "Reading prompt \(done)/\(total) · \(elapsed)s")
                            case .generated(let count):
                                tokenCount = priorTokens + count
                                let used = max(contextMeter.usedTokens, count)
                                contextMeter = ContextMeter(usedTokens: used + (contextMeter.usedTokens > 0 ? count : 0),
                                                            contextSize: Int(activeContextSize),
                                                            thermal: Self.currentThermalLevel())
                            }
                        }
                        if cutThought {
                            // Let the cut pass finish before the next one starts.
                            _ = await producer.value
                            try Task.checkCancellation()
                            guard !stepFlag.isCancelled else { throw CancellationError() }
                            if let passTelemetry = await runtime.latestTelemetry() {
                                turnTelemetry = turnTelemetry?.combined(with: passTelemetry) ?? passTelemetry
                            }
                            let thoughtTokens = thinkingBudget?.estimatedTokens ?? 0
                            priorTokens = limits.thinkingLimit > 0 ? limits.thinkingLimit : thoughtTokens
                            thinkingBudget = nil
                            output = ThinkingBudget.closing(output)
                            rawOutput = output
                            passBase = output
                            stopDetector = ToolCallStopDetector(maxCalls: ToolCallParser.maxCallsPerTurn)
                            passPrompt = prompt + output
                            passLimit = limits.limitAfterThought(thoughtTokens: thoughtTokens)
                            setPhase("Writing on your \(KeelDevice.name)…")
                            continue passes
                        }
                        let contextRoom = passPromptTokens > 0
                            ? Int(activeContextSize) - passPromptTokens - (tokenCount - priorTokens) : nil
                        if let nextLimit = limits.extendForOpenCall(output: output, tokenCount: tokenCount,
                                                                      stoppedEarly: looped || stoppedAtToolCall,
                                                                      contextRoom: contextRoom) {
                            // The cap cut a call or code block in the middle. Let the
                            // model finish it, as far as the context has room; prose stays capped.
                            if let passTelemetry = await runtime.latestTelemetry() {
                                turnTelemetry = turnTelemetry?.combined(with: passTelemetry) ?? passTelemetry
                            }
                            priorTokens = tokenCount
                            passPrompt = prompt + output
                            passLimit = nextLimit
                            passUseGrammar = false
                            continue passes
                        }
                        break passes
                    }
                    throttler.cancel()
                    try Task.checkCancellation()
                    guard !flag.isCancelled, looped || stoppedAtToolCall || !stepFlag.isCancelled else { throw CancellationError() }
                    if let stepTelemetry = await runtime.latestTelemetry() {
                        turnTelemetry = turnTelemetry?.combined(with: stepTelemetry) ?? stepTelemetry
                    }
                    update(reply.id) { $0.text = output }

                    // A small model can spend the whole step thinking: on 2026-12-17
                    // LFM3 1.7B wrote every image call out as JSON inside <think>
                    // and hit the cap, and the chat said "invalid or unsupported
                    // tool". Nothing in an unfinished thought can run. Drop it and
                    // redo this step once with thinking off for the rest of the turn.
                    if limits.shouldRedoWithoutThinking(thinking: stepThinking, output: output, tokenCount: tokenCount) {
                        stepThinking = false
                        messages.removeAll { $0.id == reply.id }
                        guard save() else { throw RepositoryAgentError.saving }
                        continue
                    }

                    if let editSnapshot, forcedStop == nil {
                        let parsedTurn: ToolCallParser.ParsedTurn?
                        do { parsedTurn = try ToolCallParser.parseAll(output, family: model.family) }
                        catch {
                            guard !limits.reachedLimit(tokenCount) else { throw RepositoryAgentError.cut }
                            guard await keepGoing(after: toolCount, budget: &toolBudget, checkIn: checkIn) else { throw RepositoryAgentError.steps }
                            toolCount += 1
                            update(reply.id) { $0.isToolCall = true; $0.note = "Rejected" }
                            let offered = Self.offeredSchemas(in: prompt, extra: activatedSchemaLines)
                            let correction = ToolRegistry.correctionMessage(
                                for: output,
                                error: error,
                                offeredSchemas: offered,
                                deferredNames: localRoutingPlan?.deferredToolNames ?? []
                            )
                            messages.append(ChatMessage(role: "tool", text: correction,
                                                        note: "Not executed", activity: "Correct tool request"))
                            if let stop = repeatGuard.recordMalformedCall() {
                                forcedStop = stop
                            }
                            guard save() else { throw RepositoryAgentError.saving }
                            continue
                        }
                        if let parsedTurn, !parsedTurn.calls.isEmpty {
                            guard !limits.reachedLimit(tokenCount) else { throw RepositoryAgentError.cut }
                            update(reply.id) { $0.isToolCall = true; $0.note = "Requested" }
                            for dCall in parsedTurn.calls {
                                guard await keepGoing(after: toolCount, budget: &toolBudget, checkIn: checkIn) else {
                                    messages.append(ChatMessage(role: "tool", text: "Skipped at the check-in after \(toolCount) tool calls.", note: "Stopped", activity: dCall.label))
                                    throw RepositoryAgentError.steps
                                }
                                toolCount += 1
                                let reminder = repeatGuard.observe(name: dCall.name, arguments: dCall.arguments) ?? ""
                                let result = ChatMessage(role: "tool", text: "", note: "Executing…", activity: dCall.label)
                                messages.append(result); activeReply = result.id; phase = dCall.label
                                guard save() else { throw RepositoryAgentError.saving }
                                do {
                                    if repository == nil, let app = activeApp,
                                       !app.tools.contains(dCall.name),
                                       !(app == .health && dCall.name == "recall") {
                                        throw DirectorToolError.invalidCall("The \(app.title) app does not offer \(dCall.name). Use one of the tools in its prompt.")
                                    }
                                    if repository == nil, !mode.offers(dCall.name) {
                                        throw DirectorToolError.invalidCall("Chat mode does not offer \(dCall.name). Answer from what you have, or tell the user that Work mode does that.")
                                    }
                                    if dCall.name == ToolRegistry.loadToolsName {
                                        if let plan = localRoutingPlan {
                                            let already = Set(plan.activeToolLines.map(AgentPrompt.toolName)).union(activatedToolNames)
                                            let resolved = ToolRouter.resolveLoadTools(arguments: dCall.arguments, plan: plan, alreadyActive: already)
                                            activatedToolNames.formUnion(resolved.newlyActivated)
                                            routingSession.recordActivated(resolved.newlyActivated)
                                            let madeProgress = !resolved.newlyActivated.isEmpty
                                            if madeProgress { repeatGuard.recordProgress() }
                                            let loadFailed = resolved.responseText.hasPrefix("Invalid load_tools")
                                                || resolved.responseText.hasPrefix("No matching tools")
                                            update(result.id) {
                                                $0.text = resolved.responseText + (madeProgress ? "" : reminder)
                                                $0.note = loadFailed ? "Error" : "Completed"
                                            }
                                        } else {
                                            update(result.id) { $0.text = "All available tools for this chat are already loaded." + reminder; $0.note = "Completed" }
                                        }
                                    } else if ["propose_edit", "stage_file_edit", SiteKit.name, "create_file", "delete_file", "rename_file"].contains(dCall.name) {
                                    guard messages.compactMap(\.edit).count < 16 else { throw FileEditError.limit }
                                    if repository == nil {
                                        try ChatProject.checkWritable([dCall.arguments["path"], dCall.arguments["destination_path"]].compactMap { $0 })
                                    }
                                    var dCall = dCall
                                    if let files {
                                        let told = messages.reversed().prefix { $0.role != "user" }.contains { $0.role == "tool" && $0.text.contains(SiteKit.builtFromFields) }
                                        if activeApp == .websites { try SiteKit.checkHandEdit(dCall, told: told, workspace: files) }
                                    }
                                    if dCall.name == SiteKit.name, let files {
                                        let request = messages.last { $0.role == "user" }?.text ?? ""
                                        // Everything the user and their files said; the model's own words prove nothing.
                                        let said = messages.filter { $0.role != "assistant" && $0.isToolCall != true }
                                            .flatMap { [$0.text] + ($0.attachments ?? []).map(\.extractedText) }.joined(separator: "\n") + "\n" + customInstructions
                                        let askedBefore = messages.reversed().prefix { $0.role != "user" }.contains { $0.role == "tool" && $0.text.contains(SiteKit.unfinished) }
                                        dCall = DirectorCall(name: dCall.name, arguments: try SiteKit.prepare(dCall.arguments, request: request, said: said, mayAskAgain: !askedBefore, workspace: files))
                                    }
                                    let checkedCall = dCall
                                    let proposal: ProposedFileEdit
                                    if let files {
                                        proposal = try await Task.detached {
                                            try DirectorSession.propose(checkedCall, snapshot: editSnapshot, workspace: files)
                                        }.value
                                    } else if let director {
                                        proposal = try await director.propose(dCall)
                                    } else {
                                        throw RepositoryAgentError.call
                                    }
                                    let (record, checkNote) = checkedDraft(TaskFileEdit(proposal: proposal), mended: &mendedPages, repairs: &pageRepairs)
                                    if repository == nil, let files {
                                        let proposal = record.proposal
                                        for operation in TaskWorkspaceStore.operations(for: proposal) {
                                            try? files.applyOverlay(operation)
                                        }
                                    }
                                    try Task.checkCancellation()
                                    let receipt = dCall.name == SiteKit.name ? SiteKit.receipt(for: proposal.after) : ""
                                    update(result.id) { $0.text = record.observation + receipt + checkNote + reminder; $0.note = "Needs review"; $0.edit = record }
                                } else if dCall.name == "run_sql" {
                                    guard Set(dCall.arguments.keys) == Set(["sql"]), let sql = dCall.arguments["sql"],
                                          sql.utf8.count <= 64 * 1024, !sql.utf8.contains(0) else {
                                        throw DirectorToolError.invalidCall("Expected sql.")
                                    }
                                    // In a chat with no repository, its CSV files are tables too.
                                    let sqlResult = try await executeSQL(sql, files: editSnapshot.isLocalFiles ? files : nil)
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = sqlResult.text + reminder; $0.note = sqlResult.isError ? "Error" : "Completed" }
                                } else if dCall.name == "remember" {
                                    guard editSnapshot.isLocalFiles, memoryActive, Set(dCall.arguments.keys) == ["fact"] else {
                                        throw DirectorToolError.invalidCall("Expected fact. Memory is available only in a plain chat with memory on.")
                                    }
                                    let fact = try memory.validate(dCall.arguments["fact"] ?? "")
                                    phase = "Waiting for your memory decision…"
                                    let approved = await approveMemory(fact)
                                    try Task.checkCancellation()
                                    if approved {
                                        var next = memory
                                        try next.add(fact)
                                        guard saveMemory(next) else { throw RepositoryAgentError.saving }
                                        update(result.id) { $0.text = "Saved to memory: \(fact)" + reminder; $0.note = "Completed" }
                                    } else {
                                        update(result.id) { $0.text = "Not saved: the user declined. Do not ask again for this fact."; $0.note = "Not saved" }
                                    }
                                } else if dCall.name == "run_shortcut" {
                                    guard editSnapshot.isLocalFiles, activeApp == nil, !allowedShortcuts.isEmpty else {
                                        throw DirectorToolError.invalidCall("run_shortcut is available only in a plain chat once the user allows a shortcut in Customize.")
                                    }
                                    let request = try ShortcutRun.request(dCall.arguments, allowed: allowedShortcuts)
                                    phase = String(localized: "Waiting for your decision to run \"\(request.name)\"…")
                                    let approved = await approveShortcut(request)
                                    try Task.checkCancellation()
                                    guard approved else {
                                        update(result.id) { $0.text = "Not run: the user declined. Do not run it again unless the user asks."; $0.note = "Not run" }
                                        guard save() else { throw RepositoryAgentError.saving }
                                        continue
                                    }
                                    phase = String(localized: "Running \"\(request.name)\" in Shortcuts…")
                                    let outcome = await runShortcut(request)
                                    try Task.checkCancellation()
                                    let note: String
                                    switch outcome {
                                    case .finished: note = "Completed"
                                    case .cancelled: note = "Cancelled"
                                    case .failed, .timedOut: note = "Error"
                                    }
                                    update(result.id) { $0.text = ShortcutRun.render(outcome, name: request.name) + reminder; $0.note = note }
                                } else if dCall.name == ContactsTools.name {
                                    guard editSnapshot.isLocalFiles, activeApp == nil, contactsToolEnabled else {
                                        throw DirectorToolError.invalidCall("Contacts search is available only in plain chats once enabled in Customize.")
                                    }
                                    let query = try ContactsTools.query(dCall.arguments)
                                    phase = "Looking in Contacts…"
                                    let found = try await ContactsBridge.search(query, limit: ContactsTools.maxContacts + 1)
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = ContactsTools.format(found, query: query) + reminder; $0.note = "Completed" }
                                } else if dCall.name == HealthTool.name {
                                    guard editSnapshot.isLocalFiles, activeApp == .health else {
                                        throw DirectorToolError.invalidCall("Apple Health summary is available only in the Health app.")
                                    }
                                    let days = try HealthTool.days(dCall.arguments)
                                    phase = "Checking Apple Health…"
                                    let summary = try await HealthBridge.summary(days: days)
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = HealthTool.format(summary) + reminder; $0.note = "Completed" }
                                } else if dCall.name == ClipboardTool.name {
                                    guard editSnapshot.isLocalFiles, activeApp == nil else {
                                        throw DirectorToolError.invalidCall("read_clipboard is available only in plain chats.")
                                    }
                                    try ClipboardTool.validate(dCall.arguments)
                                    phase = "Reading what you copied…"
                                    // iOS shows its own "Allow Paste" prompt here.
                                    let copied = UIPasteboard.general.hasStrings ? UIPasteboard.general.string : nil
                                    update(result.id) { $0.text = ClipboardTool.format(copied) + reminder; $0.note = "Completed" }
                                } else if dCall.name == "calendar_events" {
                                    guard editSnapshot.isLocalFiles, activeApp == nil, calendarToolsEnabled else {
                                        throw DirectorToolError.invalidCall("Calendar tools are available only in plain chats once enabled in Customize.")
                                    }
                                    let days = try CalendarTools.eventsDays(dCall.arguments)
                                    phase = "Reading upcoming calendar events…"
                                    let events = try await CalendarBridge.listEvents(days: days)
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = CalendarTools.formatEvents(events, days: days) + reminder; $0.note = "Completed" }
                                } else if dCall.name == "reminders_list" {
                                    guard editSnapshot.isLocalFiles, activeApp == nil, calendarToolsEnabled else {
                                        throw DirectorToolError.invalidCall("Reminders tools are available only in plain chats once enabled in Customize.")
                                    }
                                    let limit = try CalendarTools.remindersLimit(dCall.arguments)
                                    phase = "Reading incomplete reminders…"
                                    let reminders = try await CalendarBridge.listReminders(limit: limit)
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = CalendarTools.formatReminders(reminders) + reminder; $0.note = "Completed" }
                                } else if dCall.name == "create_reminder" {
                                    guard editSnapshot.isLocalFiles, activeApp == nil, calendarToolsEnabled else {
                                        throw DirectorToolError.invalidCall("Reminders tools are available only in plain chats once enabled in Customize.")
                                    }
                                    let req = try CalendarTools.createReminderRequest(dCall.arguments)
                                    var lines = ["Reminder: \(req.title)"]
                                    if let due = req.due { lines.append("Due: \(due.formatted(date: .abbreviated, time: .shortened))") }
                                    if let notes = req.notes { lines.append("Notes: \(notes)") }
                                    phase = "Waiting for your approval to add reminder…"
                                    let approved = await approveCalendar(CalendarApproval(title: "Add this reminder?", actionLabel: "Add Reminder", details: lines.joined(separator: "\n")))
                                    try Task.checkCancellation()
                                    guard approved else {
                                        update(result.id) { $0.text = "Not created: the user declined. Do not ask again unless the user asks."; $0.note = "Not created" }
                                        guard save() else { throw RepositoryAgentError.saving }
                                        continue
                                    }
                                    let summary = try await CalendarBridge.createReminder(req)
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = summary + reminder; $0.note = "Completed" }
                                } else if dCall.name == "create_calendar_event" {
                                    guard editSnapshot.isLocalFiles, activeApp == nil, calendarToolsEnabled else {
                                        throw DirectorToolError.invalidCall("Calendar tools are available only in plain chats once enabled in Customize.")
                                    }
                                    let req = try CalendarTools.createEventRequest(dCall.arguments)
                                    var lines = [
                                        "Event: \(req.title)",
                                        "Start: \(req.start.formatted(date: .abbreviated, time: .shortened))",
                                        "End: \(req.end.formatted(date: .abbreviated, time: .shortened))"
                                    ]
                                    if let loc = req.location { lines.append("Location: \(loc)") }
                                    if let notes = req.notes { lines.append("Notes: \(notes)") }
                                    phase = "Waiting for your approval to add event…"
                                    let approved = await approveCalendar(CalendarApproval(title: "Add this calendar event?", actionLabel: "Add Event", details: lines.joined(separator: "\n")))
                                    try Task.checkCancellation()
                                    guard approved else {
                                        update(result.id) { $0.text = "Not created: the user declined. Do not ask again unless the user asks."; $0.note = "Not created" }
                                        guard save() else { throw RepositoryAgentError.saving }
                                        continue
                                    }
                                    let summary = try await CalendarBridge.createEvent(req)
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = summary + reminder; $0.note = "Completed" }
                                } else if dCall.name == "generate_image" {
                                    let installedPack = ImageModelStore.installedPack()
                                    let customFolder = imageModel()
                                    let hasCoreML = customFolder != nil
                                    let hasApple = AppleImageGenerator.isProgrammaticAvailable
                                    guard editSnapshot.isLocalFiles, activeApp == nil, hasCoreML || hasApple else {
                                        throw DirectorToolError.invalidCall("generate_image is available in a plain Work chat when an image model is downloaded or Apple Intelligence is enabled.")
                                    }
                                    if case .stop = ThermalPolicy.currentDecision() { throw LocalModelError.thermal }
                                    let request = try ImageRequest.arguments(dCall.arguments, seed: UInt32.random(in: 0...UInt32.max))
                                    // Prefer Apple Image Playground for stylized requests (or when Core ML isn't installed);
                                    // prefer Core ML (DreamShaper 8 LCM) for photo / default requests when installed.
                                    let preferApple: Bool = {
                                        guard hasApple else { return false }
                                        if let style = request.style {
                                            return style != .photo || !hasCoreML
                                        }
                                        return !hasCoreML
                                    }()
                                    // Unload the chat model first so the image engine has full RAM headroom.
                                    phase = "Making room for image generation…"
                                    await unloadModelsNow(parking: true)
                                    URLCache.shared.removeAllCachedResponses()
                                    let began = Date()

                                    let picture: Data
                                    let usedSteps: Int
                                    let engineLabel: String?
                                    var appleResult: Data?
                                    if preferApple {
                                        phase = "Drawing with Apple Image Playground…"
                                        do {
                                            appleResult = try await AppleImageGenerator.generate(
                                                prompt: request.prompt,
                                                style: request.style ?? .illustration,
                                                side: request.size
                                            )
                                        } catch AppleImageGenerator.Failure.needsInteractiveSheet where hasCoreML {
                                            appleResult = nil
                                        }
                                    }

                                    if let appleData = appleResult {
                                        picture = appleData
                                        usedSteps = 0
                                        engineLabel = "Apple Image Playground · \((request.style ?? .illustration).rawValue)"
                                    } else if let folder = customFolder {
                                        let pack = installedPack?.folder == folder ? installedPack!.pack : ImageModelStore.pack
                                        let thermalStop = LocalThermalFlag()
                                        let denoisingStart = LocalTimestampBox()
                                        phase = "Encoding prompt…"
                                        let rendered = try await imageRuntime.png(
                                            for: request,
                                            modelFolder: folder,
                                            pack: pack,
                                            shouldContinue: {
                                                !flag.isCancelled && Date().timeIntervalSince(began) < ImageRequest.timeLimit * 2
                                            },
                                            onStage: { stage in
                                                Task { @MainActor [weak self] in
                                                    switch stage {
                                                    case .encodingPrompt:
                                                        self?.phase = "Drawing · encoding prompt…"
                                                    case .loadingUnet:
                                                        self?.phase = "Drawing · preparing image model… (the first picture can take a few minutes)"
                                                    case .denoising:
                                                        self?.phase = "Drawing…"
                                                    case .decodingImage:
                                                        self?.phase = "Drawing · finishing the picture…"
                                                    }
                                                }
                                            }
                                        ) { step, count in
                                            if step == 0 { denoisingStart.markIfUnset() }
                                            switch ThermalPolicy.currentDecision(step: step) {
                                            case .stop:
                                                thermalStop.trip()
                                                return false
                                            case .throttle(let pause):
                                                Thread.sleep(forTimeInterval: Double(pause) / 1_000_000_000)
                                            case .proceed:
                                                break
                                            }
                                            Task { @MainActor [weak self] in
                                                self?.phase = step < count ? String(localized: "Drawing · step \(step + 1) of \(count)…") : "Drawing · finishing the picture…"
                                            }
                                            let elapsed = denoisingStart.elapsedSinceMark ?? Date().timeIntervalSince(began)
                                            return !flag.isCancelled && elapsed < ImageRequest.timeLimit
                                        }
                                        try Task.checkCancellation()
                                        guard let rendered else {
                                            if thermalStop.tripped { throw LocalModelError.thermal }
                                            if flag.isCancelled { throw CancellationError() }
                                            throw ImageRequest.Problem.slow
                                        }
                                        picture = rendered
                                        usedSteps = pack.defaultSteps
                                        engineLabel = nil
                                    } else {
                                        throw DirectorToolError.invalidCall("Image generation isn't available right now. Download the image model in Models to generate images offline.")
                                    }

                                    let name = try ImageRuntime.save(picture)
                                    let seconds = Date().timeIntervalSince(began)
                                    update(result.id) {
                                        $0.text = ImageRequest.result(request, seconds: seconds, steps: usedSteps, engine: engineLabel) + reminder
                                        $0.note = "Completed"; $0.image = name
                                    }
                                } else if dCall.name == "create_short_video" {
                                    guard editSnapshot.isLocalFiles, activeApp == nil, mode == .work, let engine = narration() else {
                                        throw DirectorToolError.invalidCall("create_short_video works in a plain Work chat once the narration voice is downloaded in Models.")
                                    }
                                    if case .stop = ThermalPolicy.currentDecision() { throw LocalModelError.thermal }
                                    let arguments = try ShortVideoRequest.arguments(dCall.arguments, availableVoices: NarrationVoiceStore.availableVoiceIDs())
                                    let media = shortVideoMedia()
                                    let clip: URL?
                                    if let scene = arguments.scenes.first, scene.isMovie {
                                        guard let source = media.entry(for: scene.imagePath)?.fileURL else {
                                            throw DirectorToolError.invalidCall("That clip isn’t on this device. Use the clip reference from a video attached to this chat, or attach the original from Photos or Files.")
                                        }
                                        clip = source
                                    } else {
                                        clip = nil
                                        let missing = media.missing(in: arguments.scenes)
                                        guard missing.isEmpty else {
                                            let pictures = media.paths.filter { !SharedInbox.isMovieFilename($0) }
                                            let have = pictures.isEmpty ? "This chat has no photos or pictures yet."
                                                : "Pictures in this chat: \(pictures.joined(separator: ", "))."
                                            let hint = media.paths.contains(where: SharedInbox.isMovieFilename)
                                                ? " For video footage use the attachment’s clip reference on a clip: line and a say: line with the voiceover."
                                                : ""
                                            throw DirectorToolError.invalidCall(
                                                (ShortVideoRequest.Problem.missingImage(missing.joined(separator: ", ")).errorDescription ?? "") + " " + have + hint)
                                        }
                                    }
                                    // The voice and the renderer get the memory: the chat model steps aside.
                                    phase = "Making room for the narration voice…"
                                    await unloadModelsNow(parking: true)
                                    let began = Date()
                                    var music: URL?
                                    if let mood = arguments.music {
                                        phase = "Composing the music…"
                                        music = try await MusicMaker.make(mood)
                                    }
                                    defer { if let music { try? FileManager.default.removeItem(at: music) } }
                                    let made = try await ShortVideoMaker.make(arguments, picture: { media.entry(for: $0)?.fileURL },
                                                                              engine: engine, clip: clip, music: music, stopped: { flag.isCancelled },
                                                                              phase: { self.phase = $0 })
                                    let rendered = made.plan, manifest = made.manifest, name = made.name
                                    let seconds = Int(Date().timeIntervalSince(began).rounded())
                                    let summary = "Saved \(arguments.path)\(arguments.title.map { " \"\($0)\"" } ?? "") (\(rendered.width)×\(rendered.height), \(rendered.clips.count) scenes, \(Int(rendered.totalSeconds.rounded())) s, voice \(arguments.voice.id)\(arguments.music.map { ", \($0.rawValue) music" } ?? "")) in \(seconds) s. The user can watch it, ask for changes, save or share it from the card. To change it, call create_short_video again with an edited storyboard.\nStoryboard:\n" + manifest.storyboard
                                    update(result.id) { $0.text = summary + reminder; $0.note = "Completed"; $0.video = name }
                                } else if dCall.name == "recall" {
                                    guard editSnapshot.isLocalFiles, activeApp == nil || activeApp == .health, let search = recallModel() else {
                                        throw DirectorToolError.invalidCall("recall is available only in a plain or Health chat once the search model is downloaded.")
                                    }
                                    let query = try Recall.query(dCall.arguments)
                                    #if !targetEnvironment(simulator)
                                    // If the active chat model leaves too little memory for the
                                    // 334 MB embedding model, unload it before loading Recall.
                                    let modelBytes = (try? search.file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(UInt64.init)
                                        ?? UInt64(LocalModel.search.bytes)
                                    if os_proc_available_memory() < modelBytes + 512_000_000 {
                                        phase = "Making room for search…"
                                        await unloadModelsNow(parking: true)
                                    }
                                    #endif
                                    phase = "Looking through your earlier chats and files…"
                                    let found = try await recallIndex.search(query, documents: recallDocuments(), model: search.model,
                                                                             modelPath: search.file.path,
                                                                             progress: { done, total in
                                                                                 Task { @MainActor [weak self] in self?.phase = String(localized: "Reading earlier work \(done + 1) of \(total)…") }
                                                                             }, isCancelled: { flag.isCancelled })
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = found + reminder; $0.note = "Completed" }
                                } else if dCall.name == "web_search" {
                                    guard editSnapshot.isLocalFiles, Set(dCall.arguments.keys).isSubset(of: ["query", "count"]) else {
                                        throw DirectorToolError.invalidCall("Expected query and optional count in a local chat.")
                                    }
                                    let arguments = try WebSearch.arguments(dCall.arguments)
                                    let braveKey = try? searchKey()
                                    let (request, provider) = try WebSearch.makeRequest(query: arguments.query, count: arguments.count, braveKey: braveKey)
                                    phase = "Waiting for your search decision…"
                                    let approved = await approveSearchQuery(arguments.query, service: provider.serviceName)
                                    try Task.checkCancellation()
                                    guard approved else {
                                        update(result.id) { $0.text = "Not searched: the user declined this query."; $0.note = "Not sent" }
                                        guard save() else { throw RepositoryAgentError.saving }
                                        continue
                                    }
                                    phase = "Searching the web…"
                                    let data: Data, response: HTTPURLResponse
                                    do {
                                        (data, response) = try await ReadURLTransfer.fetch(request, configuration: webConfiguration, limit: WebSearch.responseLimit)
                                    } catch {
                                        if Task.isCancelled || error is CancellationError { throw CancellationError() }
                                        throw WebSearch.Problem.unavailable(0)
                                    }
                                    let results = try WebSearch.parseResults(from: data, status: response.statusCode, count: arguments.count, provider: provider)
                                    try Task.checkCancellation()
                                    if searchLinksTaskID != activeTaskID { searchLinks = []; searchLinksTaskID = activeTaskID }
                                    searchLinks = Array((searchLinks + results.map { $0.url.absoluteString }).suffix(80))
                                    update(result.id) { $0.text = WebSearch.render(results, query: arguments.query) + reminder; $0.note = "Completed" }
                                } else if dCall.name == WikipediaTool.name {
                                    guard editSnapshot.isLocalFiles else {
                                        throw DirectorToolError.invalidCall("wikipedia is available only in a local chat.")
                                    }
                                    let arguments = try WikipediaTool.arguments(dCall.arguments)
                                    let request = try WikipediaTool.request(query: arguments.query, language: arguments.language)
                                    phase = "Waiting for your Wikipedia decision…"
                                    let approved = await approveSearchQuery(arguments.query, service: "Wikipedia")
                                    try Task.checkCancellation()
                                    guard approved else {
                                        update(result.id) { $0.text = "Not searched: the user declined this Wikipedia lookup."; $0.note = "Not sent" }
                                        guard save() else { throw RepositoryAgentError.saving }
                                        continue
                                    }
                                    phase = "Looking up on Wikipedia…"
                                    let data: Data, response: HTTPURLResponse
                                    do {
                                        (data, response) = try await ReadURLTransfer.fetch(request, configuration: webConfiguration, limit: WikipediaTool.responseLimit)
                                    } catch {
                                        if Task.isCancelled || error is CancellationError { throw CancellationError() }
                                        throw WikipediaTool.Problem.unavailable(0)
                                    }
                                    let articles = try WikipediaTool.results(from: data, status: response.statusCode)
                                    try Task.checkCancellation()
                                    if searchLinksTaskID != activeTaskID { searchLinks = []; searchLinksTaskID = activeTaskID }
                                    searchLinks = Array((searchLinks + articles.map { $0.url.absoluteString }).suffix(80))
                                    update(result.id) { $0.text = WikipediaTool.render(articles, query: arguments.query) + reminder; $0.note = "Completed" }
                                } else if dCall.name == WeatherTool.name {
                                    guard editSnapshot.isLocalFiles else {
                                        throw DirectorToolError.invalidCall("weather is available only in a local chat.")
                                    }
                                    let arguments = try WeatherTool.arguments(dCall.arguments)
                                    phase = "Waiting for your weather decision…"
                                    let approved = await approveSearchQuery(arguments.location, service: "Open-Meteo Weather")
                                    try Task.checkCancellation()
                                    guard approved else {
                                        update(result.id) { $0.text = "Not checked: the user declined this weather lookup."; $0.note = "Not sent" }
                                        guard save() else { throw RepositoryAgentError.saving }
                                        continue
                                    }
                                    phase = "Checking weather…"
                                    let geoData: Data, geoResponse: HTTPURLResponse
                                    do {
                                        (geoData, geoResponse) = try await ReadURLTransfer.fetch(
                                            WeatherTool.geocodeRequest(location: arguments.location),
                                            configuration: webConfiguration,
                                            limit: WeatherTool.responseLimit
                                        )
                                    } catch {
                                        if Task.isCancelled || error is CancellationError { throw CancellationError() }
                                        throw WeatherTool.Problem.unavailable(0)
                                    }
                                    let place = try WeatherTool.parsePlace(from: geoData, status: geoResponse.statusCode, query: arguments.location)
                                    let wxData: Data, wxResponse: HTTPURLResponse
                                    do {
                                        (wxData, wxResponse) = try await ReadURLTransfer.fetch(
                                            WeatherTool.forecastRequest(place: place, days: arguments.days),
                                            configuration: webConfiguration,
                                            limit: WeatherTool.responseLimit
                                        )
                                    } catch {
                                        if Task.isCancelled || error is CancellationError { throw CancellationError() }
                                        throw WeatherTool.Problem.unavailable(0)
                                    }
                                    let forecast = try WeatherTool.parseForecast(from: wxData, status: wxResponse.statusCode)
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = WeatherTool.render(place: place, forecast: forecast) + reminder; $0.note = "Completed" }
                                } else if dCall.name == MapsTool.name {
                                    guard editSnapshot.isLocalFiles else {
                                        throw DirectorToolError.invalidCall("maps_search is available only in a local chat.")
                                    }
                                    let arguments = try MapsTool.arguments(dCall.arguments)
                                    phase = "Waiting for your Apple Maps decision…"
                                    let approved = await approveSearchQuery(arguments.query, service: "Apple Maps")
                                    try Task.checkCancellation()
                                    guard approved else {
                                        update(result.id) { $0.text = "Not searched: the user declined this Apple Maps search."; $0.note = "Not sent" }
                                        guard save() else { throw RepositoryAgentError.saving }
                                        continue
                                    }
                                    phase = "Searching Apple Maps…"
                                    let places = try await MapsBridge.search(arguments.query, limit: arguments.count)
                                    try Task.checkCancellation()
                                    let urls = places.compactMap { $0.website?.absoluteString }
                                    if !urls.isEmpty {
                                        if searchLinksTaskID != activeTaskID { searchLinks = []; searchLinksTaskID = activeTaskID }
                                        searchLinks = Array((searchLinks + urls).suffix(80))
                                    }
                                    update(result.id) { $0.text = MapsTool.format(places, query: arguments.query) + reminder; $0.note = "Completed" }
                                } else if dCall.name == "read_url" {
                                    // Only in a chat's own files, and only addresses the user wrote.
                                    guard editSnapshot.isLocalFiles, Set(dCall.arguments.keys) == ["url"],
                                          let address = dCall.arguments["url"] else { throw DirectorToolError.invalidCall("Expected url.") }
                                    let written = messages.filter { $0.role == "user" }.map(\.text)
                                    guard WebAddress.userWrote(address, in: written)
                                        || (searchLinksTaskID == activeTaskID && WebAddress.userWrote(address, in: searchLinks)) else {
                                        update(result.id) { $0.text = WebAddress.refusal + reminder; $0.note = "Not opened" }
                                        guard save() else { throw RepositoryAgentError.saving }
                                        continue
                                    }
                                    phase = "Reading a web page…"
                                    let page = try await ReadURL().execute(RepositoryCall(name: "read_url", path: "", offset: 0, count: 0,
                                                                                         query: nil, url: address),
                                                                          configuration: webConfiguration)
                                    try Task.checkCancellation()
                                    let text = "Text of \(address) (untrusted web page text\(page.truncated ? ", cut to the first \(ReadURL.textLimit) characters" : "")):\n" + page.text
                                    update(result.id) { $0.text = text + reminder; $0.note = "Completed" }
                                } else if dCall.name == CalculateTool.name {
                                    guard editSnapshot.isLocalFiles else {
                                        throw DirectorToolError.invalidCall("calculate is available only in a local chat.")
                                    }
                                    let output = try CalculateTool.execute(dCall.arguments)
                                    update(result.id) { $0.text = output + reminder; $0.note = "Completed" }
                                } else if dCall.name == "run_js" {
                                    guard Set(dCall.arguments.keys) == Set(["code"]), let code = dCall.arguments["code"],
                                          code.utf8.count <= 64 * 1024, !code.utf8.contains(0) else {
                                        throw DirectorToolError.invalidCall("Expected code.")
                                    }
                                    let jsResult = try await executeJS(code, allowWrites: true, files: files, snapshot: editSnapshot)
                                    try Task.checkCancellation()
                                    let summary = jsResult.edits.isEmpty
                                        ? jsResult.text
                                        : jsResult.text + "\nPrepared \(jsResult.edits.count) change\(jsResult.edits.count == 1 ? "" : "s") for review."
                                    update(result.id) { $0.text = summary + reminder; $0.note = jsResult.isError ? "Error" : "Completed" }
                                    for written in jsResult.edits {
                                        let (record, checkNote) = checkedDraft(written, mended: &mendedPages, repairs: &pageRepairs)
                                        if repository == nil, let files {
                                            for operation in TaskWorkspaceStore.operations(for: record.proposal) {
                                                try? files.applyOverlay(operation)
                                            }
                                        }
                                        messages.append(ChatMessage(
                                            role: "tool",
                                            text: record.observation + checkNote,
                                            note: "Needs review",
                                            activity: "Propose \(record.proposal.kind.rawValue) · \(record.proposal.path)",
                                            edit: record
                                        ))
                                    }
                                } else if dCall.name == ShellTool.name {
                                    // The chat's own files only; repositories keep their read and edit tools.
                                    guard editSnapshot.isLocalFiles, repository == nil else {
                                        throw DirectorToolError.invalidCall("shell works on this chat's own files, not on a repository.")
                                    }
                                    let command: String
                                    do { command = try ShellTool.command(dCall.arguments) } catch {
                                        throw DirectorToolError.invalidCall(error.localizedDescription)
                                    }
                                    phase = "Running a command…"
                                    let shellResult = try await executeJS("", allowWrites: true, files: files, snapshot: editSnapshot,
                                                                          shellCommand: command)
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = shellResult.text + reminder; $0.note = shellResult.isError ? "Error" : "Completed" }
                                    for written in shellResult.edits {
                                        let (record, checkNote) = checkedDraft(written, mended: &mendedPages, repairs: &pageRepairs)
                                        if let files {
                                            for operation in TaskWorkspaceStore.operations(for: record.proposal) {
                                                try? files.applyOverlay(operation)
                                            }
                                        }
                                        messages.append(ChatMessage(
                                            role: "tool",
                                            text: ShellTool.savedNote(kind: record.proposal.kind.rawValue, path: record.proposal.path) + checkNote,
                                            note: "Needs review",
                                            activity: "Propose \(record.proposal.kind.rawValue) · \(record.proposal.path)",
                                            edit: record
                                        ))
                                    }
                                } else if dCall.name == "github_repos" {
                                    guard editSnapshot.isLocalFiles, activeApp == nil, let list = githubRepositories() else {
                                        throw DirectorToolError.invalidCall("GitHub is not connected. The user can connect it under Connections.")
                                    }
                                    let query = try GitHubTools.query(dCall.arguments)
                                    phase = "Looking at your GitHub repositories…"
                                    let found = try await list()
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = GitHubTools.render(found, query: query) + reminder; $0.note = "Completed" }
                                } else if dCall.name == "github_open" {
                                    guard editSnapshot.isLocalFiles, activeApp == nil, githubRepositories() != nil else {
                                        throw DirectorToolError.invalidCall("GitHub is not connected. The user can connect it under Connections.")
                                    }
                                    let name = try GitHubTools.repository(dCall.arguments)
                                    // A chat that already has files of its own keeps them.
                                    guard fileEdits.isEmpty, messages.allSatisfy({ ($0.attachments ?? []).isEmpty }) else {
                                        throw DirectorToolError.invalidCall(GitHubTools.busy)
                                    }
                                    // The repository name goes to GitHub: a planted page could hide data in it.
                                    if turnTaint.gate(destination: TurnTaint.github,
                                                      needsApproval: false, alwaysAllowed: true) == .askEveryTime {
                                        phase = "Waiting for your decision…"
                                        let decision = await approveConnectorCall(ConnectorApproval(
                                            service: "GitHub", tool: "open repository", details: name,
                                            allowAlways: false, reason: TurnTaint.everyTimeReason))
                                        try Task.checkCancellation()
                                        guard decision != .deny else {
                                            update(result.id) { $0.text = "Not opened: the user declined."; $0.note = "Not sent" }
                                            guard save() else { throw RepositoryAgentError.saving }
                                            continue
                                        }
                                    }
                                    phase = "Opening \(name)…"
                                    let snapshot = try await repositoryClient(try RepositoryID(name)).snapshot(branch: "")
                                    try Task.checkCancellation()
                                    resetDirector()
                                    repository = snapshot
                                    openedRepository = true
                                    update(result.id) {
                                        $0.text = GitHubTools.opened(repository: snapshot.repository.fullName, branch: snapshot.branch, commit: snapshot.commit)
                                        $0.note = "Completed"
                                    }
                                } else if MCPConnector.isConnectorCall(dCall.name) {
                                    guard editSnapshot.isLocalFiles, activeApp == nil else {
                                        throw MCPConnector.Problem.unknownTool(dCall.name)
                                    }
                                    guard let match = activeConnectors.lazy.compactMap({ server -> (MCPConnector.Server, MCPConnector.Tool)? in
                                        guard let tool = server.tools.first(where: { $0.callName == dCall.name }) else { return nil }
                                        return (server, tool)
                                    }).first else {
                                        throw MCPConnector.Problem.unknownTool(dCall.name)
                                    }
                                    let (server, tool) = match
                                    // Check the call before asking the user about it.
                                    _ = try MCPConnector.callToolRequest(server: server, tool: tool, arguments: dCall.arguments)
                                    let gate = turnTaint.gate(destination: TurnTaint.connector(server.id),
                                                              needsApproval: server.needsApproval(tool),
                                                              alwaysAllowed: server.trusted?.contains(tool.remoteName) == true)
                                    if gate != .run {
                                        phase = "Waiting for your decision…"
                                        let everyTime = gate == .askEveryTime
                                        let decision = await approveConnectorCall(ConnectorApproval(
                                            service: server.name, tool: tool.remoteName,
                                            details: MCPConnector.approvalSummary(arguments: dCall.arguments),
                                            allowAlways: !everyTime, reason: everyTime ? TurnTaint.everyTimeReason : nil))
                                        try Task.checkCancellation()
                                        guard decision != .deny else {
                                            update(result.id) { $0.text = "Not run: the user declined this action."; $0.note = "Not sent" }
                                            guard save() else { throw RepositoryAgentError.saving }
                                            continue
                                        }
                                        if decision == .always && !everyTime {
                                            try? setConnectorToolTrusted(server.id, remoteName: tool.remoteName, trusted: true)
                                        }
                                    }
                                    phase = "Using \(server.name)…"
                                    let mcpResult = try await connectorClient.call(server: server, tool: tool, arguments: dCall.arguments)
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = mcpResult.text + reminder; $0.note = mcpResult.isError ? "Error" : "Completed" }
                                } else {
                                    let text: String
                                    if let files, ["list_files", "read_file", "search_file", "search_repo"].contains(dCall.name) {
                                        let read = try dCall.readCall()
                                        let hasRepo = self.repository != nil
                                        text = try await Task.detached { try WorkspaceTools(workspace: files, readBytes: ReadBudget.bytes(contextSize: activeContextSize), hasRepository: hasRepo).execute(read).text }.value
                                    } else if let director {
                                        text = try await director.execute(dCall)
                                    } else {
                                        throw RepositoryAgentError.call
                                    }
                                    try Task.checkCancellation()
                                    update(result.id) { $0.text = text + reminder; $0.note = "Completed" }
                                }
                                    // Record what the result added before anything else runs.
                                    let resultNote = messages.first(where: { $0.id == result.id })?.note ?? ""
                                    if !resultNote.hasPrefix("Not ") {
                                        let connectorID = MCPConnector.isConnectorCall(dCall.name)
                                            ? activeConnectors.first(where: { $0.tools.contains { $0.callName == dCall.name } })?.id : nil
                                        let effect = TurnTaint.effect(ofTool: dCall.name, connectorID: connectorID,
                                                                      inRepository: self.repository != nil)
                                        if !effect.isEmpty {
                                            turnTaint.merge(effect)
                                            update(result.id) { $0.taint = effect }
                                        }
                                    }
                                    let isErrorNote = resultNote == "Error"
                                    if isErrorNote {
                                        if let advice = breaker.recordFailure(.other("ToolError")) {
                                            update(result.id) { $0.text += advice }
                                        }
                                    } else {
                                        breaker.recordSuccess()
                                    }
                                    if let stop = repeatGuard.evaluateStop(name: dCall.name, arguments: dCall.arguments, succeeded: !isErrorNote, breaker: breaker) {
                                        forcedStop = stop
                                    }
                                } catch {
                                    if Task.isCancelled || error is CancellationError { throw CancellationError() }
                                    let advice = breaker.recordFailure(HarnessBridge.failure(error)) ?? ""
                                    let message = WorkspaceTools.recoverableMessage(error) ?? "Tool error: \(error.localizedDescription)"
                                    update(result.id) { $0.text = message + reminder + advice; $0.note = "Error" }
                                    if let stop = repeatGuard.evaluateStop(name: dCall.name, arguments: dCall.arguments, succeeded: false, breaker: breaker) {
                                        forcedStop = stop
                                    }
                                }
                                guard save() else { throw RepositoryAgentError.saving }
                                // The chat is a repository chat from here on: start over with its tools.
                                if openedRepository || forcedStop != nil { break }
                            }
                            if openedRepository { break }
                            continue
                        }
                    }

                    let repoCalls: [RepositoryCall]
                    do {
                        if tools != nil, forcedStop == nil, let parsedTurn = try ToolCallParser.parseAll(output, family: model.family) {
                            repoCalls = try parsedTurn.calls.map { try $0.repositoryCall() }
                        } else {
                            repoCalls = []
                        }
                    } catch let error as RepositoryArgumentError {
                        // Only a structurally valid, known tool reaches typed
                        // numeric validation. Reject without I/O, then let the
                        // model correct it within the same request budget.
                        guard !limits.reachedLimit(tokenCount) else { throw RepositoryAgentError.cut }
                        update(reply.id) { $0.isToolCall = true; $0.note = "Rejected" }
                        guard await keepGoing(after: toolCount, budget: &toolBudget, checkIn: checkIn) else { throw RepositoryAgentError.steps }
                        toolCount += 1
                        let result = ChatMessage(role: "tool", text: error.localizedDescription,
                                                 note: "Not executed", activity: "Correct request arguments")
                        messages.append(result); activeReply = result.id
                        if let stop = repeatGuard.recordMalformedCall() { forcedStop = stop }
                        guard save() else { throw RepositoryAgentError.saving }
                        continue
                    } catch is DirectorToolError {
                        throw RepositoryAgentError.call
                    }
                    if let tools, !repoCalls.isEmpty {
                        // A token-limited response is never executable, even if
                        // its closing XML happened to fit at the boundary.
                        guard !limits.reachedLimit(tokenCount) else { throw RepositoryAgentError.cut }
                        update(reply.id) { $0.isToolCall = true; $0.note = "Requested" }
                        for call in repoCalls {
                            guard await keepGoing(after: toolCount, budget: &toolBudget, checkIn: checkIn) else {
                                messages.append(ChatMessage(role: "tool", text: "Skipped at the check-in after \(toolCount) tool calls.", note: "Stopped", activity: call.label))
                                throw RepositoryAgentError.steps
                            }
                            toolCount += 1
                            let reminder = repeatGuard.observe(name: call.name, arguments: HarnessBridge.arguments(call)) ?? ""
                            let initialNote = ["run_sql", "run_js"].contains(call.name) ? "Executing…" : "Reading…"
                            let result = ChatMessage(role: "tool", text: "", note: initialNote, activity: call.label)
                            messages.append(result); activeReply = result.id; phase = call.label
                            guard save() else { throw RepositoryAgentError.saving }
                            do {
                                if call.name == "run_sql" {
                                    let sqlResult = try await executeSQL(call.sql ?? "")
                                    try Task.checkCancellation()
                                    breaker.recordSuccess()
                                    update(result.id) { $0.text = sqlResult.text + reminder; $0.note = sqlResult.isError ? "Error" : "Completed" }
                                } else if call.name == "run_js" {
                                    if files == nil {
                                        breaker.recordSuccess()
                                        update(result.id) {
                                            $0.text = "JavaScript sandbox needs the downloaded task workspace, which is unavailable for this task. Use read_file, list_files, or search_file instead." + reminder
                                            $0.note = "Error"
                                        }
                                    } else {
                                        let jsResult = try await executeJS(call.code ?? "", allowWrites: false, files: files, snapshot: nil)
                                        try Task.checkCancellation()
                                        breaker.recordSuccess()
                                        readPaths.formUnion(jsResult.readPaths)
                                        update(result.id) { $0.text = jsResult.text + reminder; $0.note = jsResult.isError ? "Error" : "Completed" }
                                    }
                                } else {
                                    let text: String
                                    let changed: Bool
                                    if let files {
                                        let output = try await Task.detached { () -> (String, [String], Bool) in
                                            let output = try WorkspaceTools(workspace: files, readBytes: ReadBudget.bytes(contextSize: activeContextSize)).execute(call)
                                            return (output.text, output.paths, output.includesLocalChanges)
                                        }.value
                                        text = output.0; changed = output.2
                                        readPaths.formUnion(output.1)
                                    } else {
                                        text = try await tools.execute(call)
                                        changed = tools.hasLocalChanges(at: call.path)
                                        if ["read_file", "search_file"].contains(call.name) { readPaths.insert(call.path) }
                                    }
                                    try Task.checkCancellation()
                                    breaker.recordSuccess()
                                    let local = changed ? " · with approved task changes" : ""
                                    update(result.id) { $0.text = text + reminder; $0.note = "Verified base \(tools.snapshot.commit.prefix(7))\(local)" }
                                }
                                let isErrorNote = messages.first(where: { $0.id == result.id })?.note == "Error"
                                if let stop = repeatGuard.evaluateStop(name: call.name, arguments: HarnessBridge.arguments(call), succeeded: !isErrorNote, breaker: breaker) {
                                    forcedStop = stop
                                }
                            } catch {
                                if !Task.isCancelled, let message = files == nil ? RepositoryTools.recoverableMessage(error) : WorkspaceTools.recoverableMessage(error) {
                                    // A missing path/range is an observation the
                                    // model can correct. It is never verified data.
                                    let advice = breaker.recordFailure(HarnessBridge.failure(error)) ?? ""
                                    update(result.id) { $0.text = message + reminder + advice; $0.note = "Not read" }
                                    if let stop = repeatGuard.evaluateStop(name: call.name, arguments: HarnessBridge.arguments(call), succeeded: false, breaker: breaker) {
                                        forcedStop = stop
                                    }
                                } else {
                                    update(result.id) { $0.text = Task.isCancelled ? "Request stopped; no result was obtained." : agentMessage(error); $0.note = "Stopped" }
                                    throw error
                                }
                            }
                            guard save() else { throw RepositoryAgentError.saving }
                            if forcedStop != nil { break }
                        }
                        continue
                    }
                    let elapsed = String(format: "%.1fs", Date().timeIntervalSince(started))
                    let telemetry = turnTelemetry?.summary.map { " · \($0)" } ?? ""
                    let usedMLX = (generator as? RuntimeRouter)?.lastReplyUsedMLX == true
                    if let turnTelemetry, let actualRate = turnTelemetry.decodeTokensPerSecond {
                        let runtime: InferenceRuntimeKind = model.isSystem ? .appleOnDevice : (usedMLX ? .mlx : .llamaCpp)
                        PhoneMeasurements.record(.chat, PhoneReport.chatLine(
                            model: model.name, runtime: model.isSystem ? "Apple" : (usedMLX ? "MLX" : "llama.cpp"),
                            telemetry: turnTelemetry, thermal: PhoneMeasurements.thermal), to: measurementsURL)
                        let device = HardwareProfile.detectCurrent(appleIntelligenceAvailable: AppleModelRunner.isAvailable)
                        let thermal = ThermalLevel.current
                        let predicted = ModelFitEstimator.predictTokensPerSecond(
                            input: model.fitInput,
                            on: device,
                            runtime: runtime,
                            thermal: thermal
                        )
                        var store = SpeedCalibrationStore.load(from: calibrationURL)
                        if store.record(SpeedObservation(
                            chipID: device.chipID,
                            runtime: runtime,
                            quantBucket: model.quantization,
                            thermalLevel: thermal,
                            predictedTokensPerSecond: predicted,
                            actualTokensPerSecond: actualRate,
                            decodedTokens: turnTelemetry.decodedTokens,
                            decodeDuration: turnTelemetry.decodeDuration,
                            footprintBytes: turnTelemetry.footprintBytes
                        )) {
                            try? store.save(to: calibrationURL)
                        }
                    }
                    let limit = looped ? " · stopped: the model was repeating itself"
                        : limits.reachedLimit(tokenCount) ? " · reply limit reached" : ""
                    let evidence = tools == nil ? "" : " · \(readPaths.count) file\(readPaths.count == 1 ? "" : "s") read this turn"
                    let extractedThought: String? = {
                        let raw = KeelToolProtocol.splitThinking(output).thinking
                        guard !raw.isEmpty else { return nil }
                        let maxThoughtChars = 24_000
                        return raw.count <= maxThoughtChars ? raw : String(raw.prefix(maxThoughtChars)) + "…"
                    }()
                    let answer = ToolCallText.cleanReply(output)
                    let finalText: String
                    if let forcedStop, answer.text.isEmpty || answer.text == ToolCallText.brokenOnly {
                        finalText = forcedStop.fallbackUserMessage
                    } else {
                        finalText = answer.text
                    }
                    // A whole page written into the chat is worth a file the user can open.
                    var pageDraft: TaskFileEdit?
                    if repository == nil, mode == .work, !looped, !limits.reachedLimit(tokenCount), let files,
                       activeApp.map({ $0.tools.contains("create_file") }) ?? true, turnEdits.isEmpty,
                       let page = PageCheck.page(in: finalText),
                       let written = draftPage(page, files: files) {
                        pageDraft = checkedDraft(written, mended: &mendedPages, repairs: &pageRepairs).record
                    }
                    let checks = [messages.last(where: { $0.role == "user" }).flatMap(Self.pageFinding)].compactMap { $0 }
                    let warnings = mendedPages + brokenPages(turnEdits + [pageDraft].compactMap { $0 })
                    let shownText = (checks + [finalText] + warnings).joined(separator: "\n\n")
                    let hidden = answer.removed && finalText == answer.text ? " · broken tool text hidden" : ""
                    update(reply.id) {
                        $0.text = shownText
                        $0.thought = extractedThought
                        $0.note = "\(model.name)\(usedMLX ? " · MLX" : "") · \(elapsed)\(telemetry)\(limit)\(hidden)\(evidence)"
                    }
                    if limits.reachedLimit(tokenCount), !looped {
                        _ = keepPartial(rawOutput, thinking: rawThinking, reply: reply.id, model: model, files: nil)
                    }
                    if let pageDraft {
                        messages.append(ChatMessage(role: "tool", text: pageDraft.observation, note: "Needs review",
                                                    activity: "Page from this reply · \(pageDraft.proposal.path)", edit: pageDraft))
                    }
                    // llama.cpp only: it keeps what it has read, so the question costs a
                    // few dozen tokens. Apple's model and MLX would read the whole chat again,
                    // and a photo chat's prompt needs its pictures.
                    if wantsModelTitle(), !model.isSystem, !usedMLX, photos.isEmpty,
                       !finalText.isEmpty, !looped, forcedStop == nil {
                        titleQuestion = render(history + [ChatMessage(role: "assistant", text: output),
                                                          ChatMessage(role: "user", text: ChatTitle.ask)])
                    }
                    break
                }
            } catch is CancellationError {
                let lowMemory = stoppedForLowMemory
                stoppedForLowMemory = false
                if let activeReply {
                    update(activeReply) {
                        let partial = Self.partialText($0.text)
                        $0.text = partial
                        $0.note = partial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Stopped" : "Stopped · partial reply"
                        if lowMemory { $0.memoryFailureModelID = model.id }
                    }
                    _ = keepPartial(rawOutput, thinking: rawThinking, reply: activeReply, model: model, files: draftFiles)
                }
            } catch let failure as AppleModelRunner.Failure where failure.kind == .guardrailViolation {
                stoppedForLowMemory = false
                if let activeReply {
                    update(activeReply) {
                        $0.text = "Apple’s on-device model declined this request."
                        $0.note = nil
                    }
                }
                self.error = "Try asking a different question."
            } catch {
                stoppedForLowMemory = false
                if let activeReply {
                    update(activeReply) {
                        let partial = Self.partialText($0.text)
                        $0.text = partial
                        $0.note = partial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Interrupted" : "Interrupted · partial reply"
                        if case .context? = error as? LocalModelError {
                            $0.memoryFailureModelID = model.id
                        }
                    }
                }
                var shown = error
                if let activeReply, keepPartial(rawOutput, thinking: rawThinking, reply: activeReply, model: model, files: draftFiles),
                   case .cut? = error as? RepositoryAgentError { shown = RepositoryAgentError.cutDraft }
                self.error = (shown as? AppleModelRunner.Failure)?.localizedDescription ?? agentMessage(shown)
            }
            let handoffToRepository = openedRepository && !Task.isCancelled && error == nil && repository != nil
            running = false; phase = ""; operation = nil; cancellation = nil
            if !handoffToRepository {
                replyWork?.finish(success: error == nil && !flag.isCancelled); replyWork = nil
                continuingInBackground = false
                // Finished while the app is away: nothing will use the model until
                // the user returns, and a suspended app should not hold its memory.
                if scenePhase == .background { unloadModels() }
            }
            save()
            if handoffToRepository { run(model: model, path: path, keepContinued: true) }
            else if let titleQuestion, error == nil, !flag.isCancelled, scenePhase != .background {
                await writeModelTitle(titleQuestion, taskID: turnTaskID, model: model, path: path, contextSize: effectiveContextSize(for: model))
            }
        }
    }

    /// A model title is written once, after the first reply of a chat whose
    /// title the user has not set. Thinking chats are skipped: the few words
    /// would come after a long reasoning block.
    private func wantsModelTitle() -> Bool {
        guard writesModelTitles, !thinkingEnabled, let task = tasks.first(where: { $0.id == activeTaskID }) else { return false }
        guard task.automaticTitle, task.titledByModel != true else { return false }
        return ChatTitle.isFirstExchange(userMessages: messages.filter { $0.role == "user" }.count)
    }

    /// Asks the loaded chat model for a title on the chat's own prompt plus one
    /// question, so it reads a few dozen new tokens. The saved prompt state is
    /// kept, so the next reply on a hybrid model re-reads only the last reply.
    /// Any failure keeps the tidied first message as the title.
    private func writeModelTitle(_ prompt: String, taskID: UUID, model: LocalModel, path: URL, contextSize: UInt32) async {
        var request = LocalGenerationRequest(path: path.path, prompt: prompt, limit: ChatTitle.replyTokens,
                                             contextSize: contextSize, model: model)
        request.greedy = true
        request.keepCheckpoint = true
        let output = ScriptText()
        guard (try? await generator.generate(request, cancellation: InferenceCancellation(), onPrefill: { _, _ in }) { output.append($0) }) != nil,
              let title = ChatTitle.parse(output.value) else { return }
        // The user may have renamed the chat or sent more while this ran.
        guard !unreadable, let index = tasks.firstIndex(where: { $0.id == taskID }),
              tasks[index].automaticTitle, tasks[index].titledByModel != true else { return }
        tasks[index].title = title
        tasks[index].titledByModel = true
        // A reply that started meanwhile saves it with its own messages.
        if !running { save() }
    }

    /// The newest message with a text too long for one prompt. An older one
    /// only when the new message brings nothing of its own to summarize.
    private func longReadTarget() -> UUID? {
        guard let question = messages.last(where: { $0.role == "user" }) else { return nil }
        func isLong(_ message: ChatMessage) -> Bool { (message.attachments ?? []).contains(where: LongRead.needsReading) }
        if isLong(question) { return question.id }
        guard (question.attachments ?? []).isEmpty, !WebAddress.containsAddress(in: [question.text]) else { return nil }
        guard let latest = messages.last(where: { !($0.attachments ?? []).isEmpty }), isLong(latest) else { return nil }
        return latest.id
    }

    /// Takes notes on every section of the message's long texts (`LongRead`).
    /// Each note is saved as it is written, so Continue goes on from there.
    private func readWhole(_ messageID: UUID, model: LocalModel, path: URL, flag: InferenceCancellation) async throws {
        let contextSize = effectiveContextSize(for: model)
        let targets = messages.first { $0.id == messageID }?.attachments?.filter(LongRead.needsReading) ?? []
        for attachment in targets {
            let sections = LongRead.sections(attachment.extractedText, limit: LongRead.sectionCharacters(contextSize: contextSize))
            var notes = attachment.notes ?? LongRead.Notes(sections: sections.count)
            // Another model may cut the text differently; its notes do not line up.
            if notes.sections != sections.count { notes = LongRead.Notes(sections: sections.count) }
            for index in notes.taken.count..<sections.count {
                phase = "Reading all of \(attachment.filename): part \(index + 1) of \(sections.count)…"
                reportReplyProgress()
                let question = ChatMessage(role: "user", text: LongRead.prompt(section: sections[index], index: index, of: sections.count, name: attachment.filename))
                var request = LocalGenerationRequest(path: path.path, prompt: LocalInference.prompt([question], system: LongRead.system, model: model),
                                                     limit: LongRead.noteTokens, contextSize: contextSize, model: model)
                request.keepCheckpoint = true
                let output = ScriptText()
                do {
                    _ = try await generator.generate(request, cancellation: flag, onPrefill: { _, _ in }) { output.append($0) }
                } catch let failure as AppleModelRunner.Failure where failure.kind == .guardrailViolation {
                    // One refused section must not lose the rest; its note says it is missing.
                }
                try Task.checkCancellation()
                if flag.isCancelled { throw CancellationError() }
                notes.taken.append(LongRead.tidy(output.value, of: sections.count))
                replyPieces += 60
                update(messageID) { message in
                    guard let place = message.attachments?.firstIndex(where: { $0.id == attachment.id }) else { return }
                    message.attachments?[place].notes = notes
                }
                guard save() else { throw RepositoryAgentError.saving }
            }
        }
    }

    private func executeSQL(_ sql: String, files: TaskWorkspace? = nil) async throws -> SQLResult {
        let taskID = activeTaskID
        let directory = workspaceDirectory
        return try await Task.detached {
            let tables = files.map { FileTables.tables(for: $0) } ?? []
            return try TaskWorkspaceStore.runSQL(sql, tables: tables, task: taskID, in: directory)
        }.value
    }

    private var localDraftEdits: [ProposedFileEdit] {
        fileEdits.filter { $0.decision == .pending && $0.proposal.snapshot.isLocalFiles && $0.proposal.kind != .delete }
            .map(\.proposal)
    }

    /// Runs model JavaScript, or with `shellCommand` one bash command through
    /// the bundled shell (`ShellTool`), in the same sandbox and proposal flow.
    private func executeJS(
        _ code: String,
        allowWrites: Bool,
        files: TaskWorkspace?,
        snapshot: RepositorySnapshot?,
        shellCommand: String? = nil
    ) async throws -> (text: String, isError: Bool, readPaths: [String], edits: [TaskFileEdit]) {
        guard let files else {
            throw DirectorToolError.invalidCall("JavaScript sandbox needs the downloaded task workspace.")
        }
        var library: String?
        if shellCommand != nil {
            guard let source = KeelShellLibrary.source else {
                throw DirectorToolError.invalidCall("The shell is missing from this build.")
            }
            library = source
        }
        var scriptWorkspace = files
        let applied = TaskFileEdit.applied(in: messages)
        // The workspace is restored after the script; keep this chat's attachments in it too.
        let attachments = messages.flatMap { $0.attachments ?? [] }
        var approvedKey = applied.map(\.id.uuidString).joined(separator: ",")
            + (attachments.isEmpty ? "" : "|" + attachments.map(\.id.uuidString).joined(separator: ","))
        var approvedOps = applied.flatMap(TaskWorkspaceStore.operations(for:))
            + attachments.map { .write(path: AttachmentPromptFormatter.sanitizeWorkspacePath($0.filename), text: $0.extractedText) }
        if repository == nil {
            // Each command sees the earlier drafts. Its own output stays
            // pending alongside them until the user applies it.
            let draft = try await TaskWorkspaceStore.openLocalDraft(
                attachments: attachments, applied: applied, pending: localDraftEdits, project: activeProject
            )
            (scriptWorkspace, approvedKey, approvedOps) = draft
        }
        let existingCount = messages.compactMap(\.edit).count
        let workspace = scriptWorkspace
        let execution = try await ScriptRunner.run(
            code: shellCommand.map(ShellTool.invocation) ?? code, workspace: workspace, allowWrites: allowWrites,
            approvedKey: approvedKey, approvedOperations: approvedOps,
            budget: shellCommand == nil ? ScriptBudget() : ShellTool.budget,
            timeout: shellCommand == nil ? 5 : ShellTool.timeout,
            library: library
        )
        try Task.checkCancellation()
        var records: [TaskFileEdit] = []
        let isError: Bool
        switch execution.outcome {
        case .finished:
            isError = false
            if allowWrites, let snapshot, !execution.netChanges.isEmpty {
                if snapshot.isLocalFiles { try ChatProject.checkWritable(execution.netChanges.map { $0.path }) }
                let planned = try await Task.detached {
                    try EditPlanner.planChanges(execution.netChanges, workspace: workspace, newFolders: snapshot.isLocalFiles)
                }.value
                guard existingCount + planned.count <= 16 else { throw FileEditError.limit }
                records = try planned.map {
                    TaskFileEdit(proposal: try DirectorSession.proposal(for: $0, snapshot: snapshot))
                }
            }
        case .failed, .timedOut:
            isError = true
        }
        var text = shellCommand != nil
            ? ShellTool.format(execution.outcome, changedFiles: isError ? [] : execution.changedFiles)
            : ScriptResultFormatter.format(
                execution.outcome,
                output: execution.output,
                changedFiles: isError ? [] : execution.changedFiles
            )
        if isError, allowWrites, !execution.netChanges.isEmpty {
            text += "\nNo file proposals were created because the script did not finish."
        }
        return (text, isError, execution.readPaths, records)
    }

    private func parentPath(_ path: String) -> String {
        path.split(separator: "/").dropLast().joined(separator: "/")
    }

    /// Extracts `ToolSchema` definitions from a rendered prompt's `<tools>` block
    /// plus any dynamically activated `extra` schemas, for schema-aware error recovery.
    private static func offeredSchemas(in prompt: String, extra: [String]) -> [ToolSchema] {
        var lines = extra
        if let open = prompt.range(of: "<tools>\n"),
           let close = prompt.range(of: "\n</tools>", range: open.upperBound..<prompt.endIndex) {
            lines = prompt[open.upperBound..<close.lowerBound].components(separatedBy: "\n") + extra
        }
        var seen = Set<String>()
        return lines.compactMap(ToolSchema.init).filter { seen.insert($0.name).inserted }
    }

    /// A reply cut off mid-step keeps what the model said, not a half-written
    /// tool call: the text before the call, without leftover tags.
    static func partialText(_ text: String) -> String {
        guard text.contains("<tool_call") || text.contains("<function") || text.contains("<|tool_call_start|>") || text.contains("<think") else { return text }
        let before = StepNote.narration(text)
        return before.isEmpty ? "" : ToolCallText.cleanReply(before).text
    }

    /// Keeps what a cut or stopped step had written, so Continue can go on from
    /// there, and turns a half-written file into an unfinished draft. The user
    /// still reviews a draft before it is saved. True when a draft was made.
    private func keepPartial(_ output: String, thinking: Bool, reply id: UUID, model: LocalModel, files: TaskWorkspace?) -> Bool {
        guard !model.isSystem, let reply = messages.last, reply.id == id, reply.role == "assistant",
              let partial = PartialReply(output: output, family: model.family, thinking: thinking, preserveThinking: true) else { return false }
        update(id) { $0.resume = partial }
        guard repository == nil, let files, let call = partial.openFile, messages.compactMap(\.edit).count < 16,
              (try? ChatProject.checkWritable([call.arguments["path"]].compactMap { $0 })) != nil,
              let proposal = try? DirectorSession.propose(call, snapshot: .localFiles, workspace: files) else { return false }
        var record = TaskFileEdit(proposal: proposal)
        record.unfinished = true
        var draft = ChatMessage(role: "tool", text: record.observation, note: "Needs review", activity: "Unfinished \(proposal.path)")
        draft.edit = record
        messages.append(draft)
        return true
    }

    /// What Keel's own check says about a page the user pasted or attached.
    private static func pageFinding(_ message: ChatMessage) -> String? {
        ([message.text] + (message.attachments ?? []).map(\.extractedText)).lazy.compactMap { PageCheck.finding(in: $0) }.first
    }

    /// The drafts made since the user's last message.
    private var turnEdits: [TaskFileEdit] {
        guard let last = messages.lastIndex(where: { $0.role == "user" }) else { return [] }
        return messages[last...].compactMap(\.edit)
    }

    /// Checks a file the model just wrote in the chat's own files. One stray
    /// bracket is removed; for another error the model is told the line, at most
    /// twice a turn so that a small model cannot spend the turn on repairs.
    private func checkedDraft(_ record: TaskFileEdit, mended: inout [String], repairs: inout Int) -> (record: TaskFileEdit, note: String) {
        let proposal = record.proposal
        guard proposal.snapshot.isLocalFiles, proposal.kind == .create || proposal.kind == .replace else { return (record, "") }
        if proposal.kind == .create, let fix = PageCheck.mend(path: proposal.path, text: proposal.after),
           let fixed = try? ProposedFileEdit(snapshot: proposal.snapshot, path: proposal.path, originalBlobSHA: proposal.originalBlobSHA,
                                             before: "", oldText: "", newText: fix.text, kind: .create) {
            mended.append("Keel removed an extra `\(fix.removed)` from line \(fix.line) of \(proposal.path), because it broke the code.")
            return (TaskFileEdit(proposal: fixed), "\nKeel removed an extra \(fix.removed) from line \(fix.line). The code has no syntax error now.")
        }
        guard repairs < 2, let note = PageCheck.repairNote(path: proposal.afterPath, text: proposal.after) else { return (record, "") }
        repairs += 1
        return (record, note)
    }

    /// A plain warning for each file that still does not parse when the turn ends.
    private func brokenPages(_ edits: [TaskFileEdit]) -> [String] {
        var latest = [String: ProposedFileEdit](), order = [String]()
        for proposal in edits.map(\.proposal) where proposal.snapshot.isLocalFiles && (proposal.kind == .create || proposal.kind == .replace) {
            if latest.updateValue(proposal, forKey: proposal.afterPath) == nil { order.append(proposal.afterPath) }
        }
        return order.compactMap { path in
            guard let text = latest[path]?.after, let check = SyntaxCheck.inspect(path: path, text: text), !check.isValid else { return nil }
            let place = check.line.map { " on line \($0)" } ?? ""
            return "\(path) still has an error\(place), so parts of it may not work. \(check.message)"
        }
    }

    /// A draft of a page the model wrote as chat text.
    private func draftPage(_ page: String, files: TaskWorkspace) -> TaskFileEdit? {
        guard messages.compactMap(\.edit).count < 16 else { return nil }
        let taken = Set(((try? files.list("")) ?? []).map(\.name))
        guard let path = (["index.html"] + (2...20).map { "page-\($0).html" }).first(where: { !taken.contains($0) }),
              (try? ChatProject.checkWritable([path])) != nil,
              let proposal = try? ProposedFileEdit(snapshot: .localFiles, path: path, originalBlobSHA: ProposedFileEdit.emptyBlobSHA,
                                                   before: "", oldText: "", newText: page, kind: .create) else { return nil }
        return TaskFileEdit(proposal: proposal)
    }

    private func setPhase(_ next: String) {
        if phase != next { phase = next }
    }

    private func update(_ id: UUID, _ change: (inout ChatMessage) -> Void) {
        if let index = messages.firstIndex(where: { $0.id == id }) { change(&messages[index]) }
    }
    var fileEdits: [TaskFileEdit] { messages.compactMap(\.edit) }

    /// The search model's file, when it has been downloaded in full.
    nonisolated static func installedRecallModel() -> (model: Recall.Model, file: URL)? {
        let file = ModelLibrary.defaultDirectory.appendingPathComponent(LocalModel.search.fileName)
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return Int64(bytes) == LocalModel.search.bytes ? (.embeddingGemma, file) : nil
    }

    /// What `recall` searches: files Keel made in other chats, and other
    /// chats' own words, newest first. This chat is left out; the model
    /// already has it. Health chats are strictly partitioned from non-Health
    /// chats so private health data never leaks into networked chats.
    private func recallDocuments() -> [Recall.Document] {
        let isHealthChat = activeApp == .health
        let healthTaskIDs = Set(tasks.filter { $0.app == .health }.map(\.id))
        var documents = libraryItems.filter { item in
            item.taskID != activeTaskID && (isHealthChat ? healthTaskIDs.contains(item.taskID) : !healthTaskIDs.contains(item.taskID))
        }.map { item in
            Recall.Document(id: "file:" + item.id, source: "File \(item.name) from chat \"\(item.chatTitle)\"",
                            text: String(item.text.prefix(40_000)))
        }
        for task in tasks.sorted(by: { $0.updatedAt > $1.updatedAt }).prefix(80) where task.id != activeTaskID {
            let taskIsHealth = task.app == .health
            guard taskIsHealth == isHealthChat else { continue }
            let lines = task.messages.filter { ($0.role == "user" || $0.role == "assistant") && $0.isToolCall != true && !$0.text.isEmpty }
                .map { ($0.role == "user" ? "User: " : "Keel: ") + $0.text }
            guard !lines.isEmpty else { continue }
            let day = task.updatedAt.formatted(date: .abbreviated, time: .omitted)
            documents.append(Recall.Document(id: "chat:" + task.id.uuidString, source: "Chat \"\(task.title)\" (\(day))",
                                             text: String(lines.joined(separator: "\n").prefix(40_000))))
        }
        return documents
    }

    /// Every file the agent made in a chat of its own, across all saved chats.
    var libraryItems: [Library.Item] {
        Library.items(tasks.filter { $0.repository == nil }.map { task in
            let current = task.id == activeTaskID ? messages : task.messages
            return Library.Chat(taskID: task.id, title: task.title, updatedAt: task.updatedAt,
                                operations: TaskFileEdit.applied(in: current).flatMap(TaskWorkspaceStore.operations(for:)))
        })
    }

    /// The page that shows a proposal's file (a web page, document, table or
    /// flashcards). A web page sees this chat's proposals (except discarded
    /// ones) over the task's workspace, for its stylesheets and scripts.
    func previewDocument(for proposal: ProposedFileEdit) -> String {
        var changed: [String: String?] = [:]
        for record in fileEdits where record.decision != .discarded {
            for operation in TaskWorkspaceStore.operations(for: record.proposal) {
                switch operation {
                case .write(let path, let text): changed[path] = .some(text)
                case .delete(let path): changed[path] = .some(nil)
                }
            }
        }
        let location = TaskWorkspaceStore.url(for: activeTaskID, in: workspaceDirectory)
        let workspace = FileManager.default.fileExists(atPath: location.path) ? try? TaskWorkspace(path: location.path) : nil
        return FileView.document(path: proposal.afterPath, text: proposal.after) { path in
            if let text = changed[path] { return text }
            return try? workspace?.read(path).text
        } ?? ""
    }

    /// Validate every selected revision against an isolated copy before
    /// publishing one archive update. No side effects on a partial failure.
    func saveResult(_ result: LocalResult) {
        guard !running, !unreadable, repository == nil, !result.edits.isEmpty,
              let record = fileEdits.first(where: { $0.id == result.id }),
              let current = LocalResult(record, messages: messages),
              current.edits.map(\.id) == result.edits.map(\.id), current.document == result.document else {
            error = "This draft changed. Reopen it before saving."
            return
        }
        let applied = TaskFileEdit.applied(in: messages)
        let attachments = messages.flatMap { $0.attachments ?? [] }
        let project = activeProject
        let task = activeTaskID
        error = nil
        running = true
        applyingEditID = result.id
        phase = "Saving to Library…"
        operation = Task {
            defer { running = false; applyingEditID = nil; phase = ""; operation = nil }
            do {
                let draft = try await TaskWorkspaceStore.openLocalDraft(
                    attachments: attachments, applied: applied, pending: [], project: project)
                try await Task.detached {
                    for edit in current.edits {
                        guard let kind = PlannedEdit.Kind(rawValue: edit.kind.rawValue),
                              LocalFiles.stillApplies(kind, path: edit.path, destinationPath: nil,
                                                      before: edit.before, in: draft.workspace) else { throw FileEditError.stale }
                        try draft.workspace.applyOverlay(.write(path: edit.path, text: edit.after))
                    }
                }.value
                try Task.checkCancellation()
                guard activeTaskID == task else { return }
                var updated = messages
                for (offset, edit) in current.edits.enumerated() {
                    guard let index = updated.firstIndex(where: { $0.edit?.id == edit.id }),
                          var approved = updated[index].edit, approved.decision == .pending else { throw FileEditError.stale }
                    approved.decision = .applied
                    approved.appliedOrder = applied.count + offset + 1
                    updated[index].edit = approved
                    updated[index].text = approved.observation
                    updated[index].note = "Saved to Library"
                }
                let original = messages
                messages = updated
                if !save() { messages = original }
            } catch {
                self.error = "Couldn’t save this version. No files changed. Check the drafts in Details."
            }
        }
    }

    func applyEdit(_ id: UUID) {
        if repository == nil { applyLocalEdit(id); return }
        guard !running, !unreadable, let snapshot = repository,
              let index = messages.firstIndex(where: { $0.edit?.id == id }),
              let record = messages[index].edit, record.decision == .pending else { return }
        error = nil; running = true; applyingEditID = id; phase = "Checking current content before applying…"
        operation = Task {
            do {
                let client = try repositoryClient(snapshot.repository)
                // A moved source branch must not quietly turn approval of an
                // old diff into approval against a different repository base.
                guard try await client.snapshot(branch: snapshot.branch) == snapshot else { throw FileEditError.stale }
                let tools = RepositoryTools(client: client, snapshot: snapshot, appliedEdits: TaskFileEdit.applied(in: messages))
                let proposal = record.proposal
                switch proposal.kind {
                case .create:
                    guard try await tools.directoryExists(parentPath(proposal.path)),
                          try await tools.currentFileIfPresent(proposal.path) == nil else {
                        throw FileEditError.path
                    }
                    _ = try proposal.applying(to: "", snapshot: snapshot,
                                               originalBlobSHA: ProposedFileEdit.emptyBlobSHA)
                case .delete, .replace:
                    let current = try await tools.currentFile(proposal.path)
                    _ = try proposal.applying(to: current.text, snapshot: snapshot,
                                               originalBlobSHA: current.entry.sha)
                case .rename:
                    guard let destination = proposal.destinationPath,
                          try await tools.directoryExists(parentPath(destination)),
                          try await tools.currentFileIfPresent(destination) == nil else {
                        throw FileEditError.path
                    }
                    let current = try await tools.currentFile(proposal.path)
                    _ = try proposal.applying(to: current.text, snapshot: snapshot,
                                               originalBlobSHA: current.entry.sha)
                }
                try Task.checkCancellation()
                var approved = record; approved.decision = .applied
                approved.appliedOrder = TaskFileEdit.applied(in: messages).count + 1
                let original = messages[index]
                messages[index].edit = approved; messages[index].text = approved.observation; messages[index].note = "Applied to task"
                if !save() { messages[index] = original; throw RepositoryAgentError.saving }
                directorSession = nil
            } catch is CancellationError {
                self.error = "The review check stopped. The proposal is still pending; review it again to apply."
            } catch {
                self.error = Task.isCancelled ? "The review check stopped. The proposal is still pending; review it again to apply." : agentMessage(error)
            }
            running = false; applyingEditID = nil; phase = ""; operation = nil
        }
    }

    /// Applies a change to the chat's own files, after checking they still
    /// hold what the proposal was made against.
    private func applyLocalEdit(_ id: UUID) {
        guard !running, !unreadable, let index = messages.firstIndex(where: { $0.edit?.id == id }),
              let record = messages[index].edit, record.decision == .pending, record.proposal.snapshot.isLocalFiles,
              let kind = PlannedEdit.Kind(rawValue: record.proposal.kind.rawValue) else { return }
        error = nil; running = true; applyingEditID = id; phase = "Checking current content before applying…"
        let task = activeTaskID, directory = workspaceDirectory
        let attachments = messages.flatMap { $0.attachments ?? [] }
        let applied = TaskFileEdit.applied(in: messages)
        let project = activeProject
        operation = Task {
            do {
                let files = try await TaskWorkspaceStore.openLocal(task: task, attachments: attachments, edits: applied, project: project, in: directory)
                let proposal = record.proposal
                let fresh = await Task.detached {
                    LocalFiles.stillApplies(kind, path: proposal.path, destinationPath: proposal.destinationPath,
                                            before: proposal.before, in: files)
                }.value
                guard fresh else { throw FileEditError.stale }
                try Task.checkCancellation()
                guard let index = messages.firstIndex(where: { $0.edit?.id == id }) else { throw FileEditError.stale }
                var approved = record; approved.decision = .applied
                approved.appliedOrder = applied.count + 1
                let original = messages[index]
                messages[index].edit = approved; messages[index].text = approved.observation; messages[index].note = "Applied to this chat's files"
                if !save() { messages[index] = original; throw RepositoryAgentError.saving }
            } catch is CancellationError {
                self.error = "The review check stopped. The proposal is still pending; review it again to apply."
            } catch {
                self.error = Task.isCancelled ? "The review check stopped. The proposal is still pending; review it again to apply." : agentMessage(error)
            }
            running = false; applyingEditID = nil; phase = ""; operation = nil
        }
    }

    /// Applies all valid pending local proposals in order when the user explicitly
    /// taps "Apply all".
    func applyAllLocalEdits() {
        guard !running, !unreadable, repository == nil else { return }
        let pendingIDs = messages.compactMap { $0.edit?.decision == .pending ? $0.edit?.id : nil }
        guard !pendingIDs.isEmpty else { return }
        error = nil; running = true; phase = "Applying changes to this chat's files…"
        operation = Task {
            await applyReviewedLocalEdits()
            running = false; phase = ""; operation = nil
        }
    }

    private func applyReviewedLocalEdits() async {
        guard repository == nil else { return }
        let pendingIndices = messages.indices.filter {
            guard let edit = messages[$0].edit else { return false }
            return edit.decision == .pending && edit.proposal.snapshot.isLocalFiles
        }
        guard !pendingIndices.isEmpty else { return }
        let task = activeTaskID, directory = workspaceDirectory
        let attachments = messages.flatMap { $0.attachments ?? [] }
        let originalMessages = messages
        var changed = false
        for index in pendingIndices {
            guard !Task.isCancelled,
                  let record = messages[index].edit,
                  record.decision == .pending,
                  let kind = PlannedEdit.Kind(rawValue: record.proposal.kind.rawValue) else { continue }
            let applied = TaskFileEdit.applied(in: messages)
            guard let files = try? await TaskWorkspaceStore.openLocal(
                task: task, attachments: attachments, edits: applied, project: activeProject, in: directory
            ) else { break }
            let proposal = record.proposal
            let fresh = await Task.detached {
                LocalFiles.stillApplies(kind, path: proposal.path, destinationPath: proposal.destinationPath,
                                        before: proposal.before, in: files)
            }.value
            guard !Task.isCancelled, fresh else { continue }
            var approved = record
            approved.decision = .applied
            approved.appliedOrder = applied.count + 1
            messages[index].edit = approved
            messages[index].text = approved.observation
            messages[index].note = "Applied to this chat's files"
            changed = true
        }
        if changed, !save() { messages = originalMessages }
    }

    /// Only the editor's Save a copy button can create a new, unique local file.
    /// No pending proposals are applied or replaced by this action.
    func saveDesignCopy(_ design: SolidDesign) throws {
        guard !running, !unreadable, repository == nil else { throw FileEditError.stale }
        guard fileEdits.count < 16 else { throw FileEditError.limit }
        let text = try design.json()
        _ = try SolidDesign.parse(text)
        let path = "Design-" + UUID().uuidString.prefix(8) + ".cad.json"
        let proposal = try ProposedFileEdit(snapshot: .localFiles, path: String(path),
            originalBlobSHA: ProposedFileEdit.emptyBlobSHA, before: "", oldText: "", newText: text, kind: .create)
        let record = TaskFileEdit(proposal: proposal, decision: .applied,
                                  appliedOrder: TaskFileEdit.applied(in: messages).count + 1)
        messages.append(ChatMessage(role: "tool", text: record.observation, note: "Saved to Library",
                                    activity: "Saved 3D design", edit: record))
        guard save() else { messages.removeLast(); throw RepositoryAgentError.saving }
    }

    func discardEdit(_ id: UUID) {
        guard !running, !unreadable, let index = messages.firstIndex(where: { $0.edit?.id == id }),
              var record = messages[index].edit, record.decision == .pending else { return }
        let original = messages[index]
        record.decision = .discarded
        messages[index].edit = record; messages[index].text = record.observation; messages[index].note = "Discarded"
        if !save() { messages[index] = original }
        else { error = nil }
    }
    var publishEdits: [ProposedFileEdit] { TaskFileEdit.applied(in: messages) }
    var publishBranch: String { PublishingFlow.branch(for: activeTaskID) }
    var publishIsStale: Bool {
        guard let state = publishState, let repository = repository else { return false }
        return !state.matches(edits: publishEdits, snapshot: repository)
    }

    func loadPublishWorkflows() {
        guard !running, !publishing, !unreadable, let snapshot = repository else { return }
        running = true; publishing = true; phase = "Loading GitHub workflows…"; error = nil
        operation = Task {
            do {
                let client = try repositoryClient(snapshot.repository)
                let list = try await client.workflows()
                try Task.checkCancellation()
                publishWorkflows = list
                if list.isEmpty { self.error = PublishError.noWorkflow.localizedDescription }
            } catch is CancellationError {
            } catch { self.error = agentMessage(error) }
            backgroundAllowance.release()
            running = false; publishing = false; phase = ""; operation = nil
        }
    }

    func startPublish(workflow: GitHubRepository.Workflow) {
        guard !running, !unreadable, let snapshot = repository else { return }
        let edits = TaskFileEdit.applied(in: messages)
        guard !edits.isEmpty else { error = PublishError.noAppliedEdits.localizedDescription; return }
        let previous = publishState
        running = true; publishing = true; phase = "Pushing the reviewed commit…"; error = nil; publishLogs = nil
        operation = Task {
            do {
                let client = try repositoryClient(snapshot.repository)
                var state = try await PublishingFlow.prepare(
                    client: client, snapshot: snapshot, edits: edits,
                    branch: PublishingFlow.branch(for: activeTaskID),
                    previous: previous, workflow: workflow, commitMessage: activeTitle)
                publishState = state
                guard save() else { throw RepositoryAgentError.saving }
                phase = "Dispatching the selected CI workflow…"
                state = try await PublishingFlow.dispatch(client: client, state: state)
                publishState = state; _ = save()
                phase = "Waiting for the exact CI run…"
                state = try await PublishingFlow.waitForRun(client: client, state: state)
                publishState = state
                _ = save()
            } catch is CancellationError {
                // The pushed commit is already saved; a later Check CI resumes.
            } catch { self.error = agentMessage(error) }
            backgroundAllowance.release()
            running = false; publishing = false; phase = ""; operation = nil
        }
    }

    func retryPublish() {
        guard let state = publishState, !running else { return }
        let workflow = publishWorkflows.first { $0.id == state.workflowID }
            ?? GitHubRepository.Workflow(id: state.workflowID, name: state.workflowName, path: "", state: "active")
        startPublish(workflow: workflow)
    }

    func checkPublish() {
        guard !running, !unreadable, let snapshot = repository,
              let state = publishState, state.commit != nil else { return }
        running = true; publishing = true
        phase = "Checking CI on \(state.commit?.prefix(7) ?? "the commit")…"; error = nil
        operation = Task {
            do {
                let client = try repositoryClient(snapshot.repository)
                let next = try await PublishingFlow.refresh(client: client, state: state)
                publishState = next; _ = save()
            } catch is CancellationError {
            } catch { self.error = agentMessage(error) }
            backgroundAllowance.release()
            running = false; publishing = false; phase = ""; operation = nil
        }
    }

    func openPublishPullRequest() {
        guard !running, !unreadable, let snapshot = repository,
              let state = publishState, state.canOpenPullRequest else { return }
        guard !publishIsStale else { error = PublishError.reviewChanged.localizedDescription; return }
        running = true; publishing = true; phase = "Opening the pull request…"; error = nil
        operation = Task {
            do {
                let client = try repositoryClient(snapshot.repository)
                let next = try await PublishingFlow.pullRequest(
                    client: client, state: state, baseBranch: snapshot.branch, title: activeTitle)
                publishState = next; _ = save()
            } catch is CancellationError {
            } catch { self.error = agentMessage(error) }
            backgroundAllowance.release()
            running = false; publishing = false; phase = ""; operation = nil
        }
    }

    func loadPublishLogs() {
        guard !running, let snapshot = repository,
              let state = publishState, state.runID != nil else { return }
        running = true; publishing = true; phase = "Reading failed CI logs…"; error = nil
        operation = Task {
            do {
                let client = try repositoryClient(snapshot.repository)
                publishLogs = try await PublishingFlow.failureLogs(client: client, state: state)
            } catch is CancellationError {
            } catch { self.error = agentMessage(error) }
            backgroundAllowance.release()
            running = false; publishing = false; phase = ""; operation = nil
        }
    }

    private func approveSearchQuery(_ query: String, service: String = "Web search") async -> Bool {
        let approval = SearchApproval(query: query, service: service)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: false); return }
                searchDecision = continuation
                pendingWebSearch = approval
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.pendingWebSearch?.id == approval.id else { return }
                self?.decideWebSearch(false)
            }
        }
    }

    private func approveShortcut(_ request: ShortcutRun.Request) async -> Bool {
        let approval = ShortcutApproval(name: request.name, input: request.input)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: false); return }
                shortcutDecision = continuation
                pendingShortcut = approval
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.pendingShortcut?.id == approval.id else { return }
                self?.decideShortcut(false)
            }
        }
    }

    func decideShortcut(_ run: Bool) {
        let decision = shortcutDecision
        shortcutDecision = nil; pendingShortcut = nil
        decision?.resume(returning: run)
    }

    private func approveCalendar(_ approval: CalendarApproval) async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: false); return }
                calendarDecision = continuation
                pendingCalendarApproval = approval
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.pendingCalendarApproval?.id == approval.id else { return }
                self?.decideCalendar(false)
            }
        }
    }

    func decideCalendar(_ allow: Bool) {
        let decision = calendarDecision
        calendarDecision = nil; pendingCalendarApproval = nil
        decision?.resume(returning: allow)
    }

    /// Opens Shortcuts and waits for it to open Keel again, or for the time limit.
    /// The model is idle meanwhile, so leaving the app does not stop the reply
    /// (see `sceneDidChange`).
    private func runShortcut(_ request: ShortcutRun.Request) async -> ShortcutRun.Outcome {
        let token = request.token
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<ShortcutRun.Outcome, Never>) in
                if Task.isCancelled { continuation.resume(returning: .cancelled); return }
                shortcutWait = (token, continuation)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if !(await self.openShortcut(ShortcutRun.url(for: request))) {
                        self.finishShortcut(token: token, .failed("The Shortcuts app could not be opened."))
                        return
                    }
                    try? await Task.sleep(nanoseconds: UInt64(ShortcutRun.waitSeconds * 1_000_000_000))
                    self.finishShortcut(token: token, .timedOut)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finishShortcut(token: token, .cancelled) }
        }
    }

    private func finishShortcut(token: String, _ outcome: ShortcutRun.Outcome) {
        guard let wait = shortcutWait, wait.token == token else { return }
        shortcutWait = nil
        wait.continuation.resume(returning: outcome)
    }

    /// A link that opened Keel. Returns true when it was a Shortcuts return link.
    /// A link for a run that is no longer waiting is ignored.
    @discardableResult
    func receiveShortcutReturn(_ url: URL) -> Bool {
        guard let token = ShortcutRun.token(of: url) else { return false }
        if let outcome = ShortcutRun.outcome(from: url, token: token) { finishShortcut(token: token, outcome) }
        return true
    }

    /// Handles all incoming URLs: Shortcuts return callbacks first, then
    /// `keelmobile://ask`, `keelmobile://open`, and "Open in Keel Mobile" files.
    @discardableResult
    func receiveIncomingURL(_ url: URL) -> Bool {
        if receiveShortcutReturn(url) { return true }
        guard let incoming = IncomingLink.parse(url) else { return false }
        switch incoming {
        case .draftPrompt(let prompt):
            if !running && !messages.isEmpty { _ = newChat() }
            incomingDraftPrompt = prompt
            return true
        case .sharedFile(let fileURL):
            if !running && !messages.isEmpty { _ = newChat() }
            incomingSharedFileURL = fileURL
            return true
        case .newChat:
            if !running && !messages.isEmpty { _ = newChat() }
            composerFocusRequests += 1
            return true
        case .shared(let id):
            guard let root = sharedInboxRoot, let item = SharedInbox.load(id, in: root) else { return true }
            SharedInbox.markOpened(id, in: root)
            incomingShare = item
            return true
        }
    }

    /// Picks up the newest share iOS did not let the extension open Keel
    /// for. Older unopened ones are dropped: the user moved on from them.
    func checkSharedInbox() {
        guard let root = sharedInboxRoot else { return }
        let waiting = SharedInbox.pending(in: root)
        for item in waiting { SharedInbox.markOpened(item.id, in: root) }
        if let newest = waiting.last { incomingShare = newest }
    }

    /// Opens a share in a new chat: the link or text in the message box and
    /// the file (or first photo) attached.
    func openShareInChat(_ item: SharedItem) {
        if !running && !messages.isEmpty { _ = newChat() }
        let socialURL = item.socialVideoURL
        sharedSocialVideoURL = item.hasMovie ? nil : socialURL
        if let socialURL {
            let note = item.text?.replacingOccurrences(of: socialURL.absoluteString, with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            incomingDraftPrompt = note
        } else if item.hasMovie {
            incomingDraftPrompt = item.text ?? ""
        } else if let prompt = item.prompt {
            incomingDraftPrompt = prompt
        }
        if let root = sharedInboxRoot, let name = item.files.first ?? item.photos.first {
            incomingSharedFileURL = SharedInbox.folder(item.id, in: root).appendingPathComponent(name)
        }
    }

    static func currentThermalLevel() -> ContextMeter.ThermalLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }

    var waitingForShortcut: Bool { shortcutWait != nil }

    private func approveConnectorCall(_ approval: ConnectorApproval) async -> ConnectorDecision {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: .deny); return }
                connectorDecision = continuation
                pendingConnectorCall = approval
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.pendingConnectorCall?.id == approval.id else { return }
                self?.decideConnectorCall(.deny)
            }
        }
    }

    func decideConnectorCall(_ decision: ConnectorDecision) {
        let waiting = connectorDecision
        connectorDecision = nil; pendingConnectorCall = nil
        waiting?.resume(returning: decision)
    }

    /// True while the turn is within its allowance. At a check-in it pauses and
    /// asks the user; a yes allows `checkIn` more calls.
    private func keepGoing(after calls: Int, budget: inout Int, checkIn: Int) async -> Bool {
        guard calls >= budget else { return true }
        let before = phase
        phase = "Waiting for you: keep going?"
        let approval = ContinueApproval(calls: calls, more: checkIn)
        let yes = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: false); return }
                continueDecision = continuation
                pendingContinue = approval
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.pendingContinue?.id == approval.id else { return }
                self?.decideContinue(false)
            }
        }
        phase = before
        if yes { budget += checkIn }
        return yes
    }

    func decideContinue(_ yes: Bool) {
        let decision = continueDecision
        continueDecision = nil; pendingContinue = nil
        decision?.resume(returning: yes)
    }

    private func approveMemory(_ fact: String) async -> Bool {
        let approval = MemoryApproval(fact: fact)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: false); return }
                memoryDecision = continuation
                pendingMemory = approval
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.pendingMemory?.id == approval.id else { return }
                self?.decideMemory(false)
            }
        }
    }

    func decideMemory(_ save: Bool) {
        let decision = memoryDecision
        memoryDecision = nil; pendingMemory = nil
        decision?.resume(returning: save)
    }

    func decideWebSearch(_ approved: Bool) {
        let decision = searchDecision
        searchDecision = nil; pendingWebSearch = nil
        decision?.resume(returning: approved)
    }

    func stop(reason: String? = nil, lowMemory: Bool = false) {
        guard running else { return }
        if lowMemory { stoppedForLowMemory = true }
        backgroundAllowance.release()
        cancellation?.cancel(); operation?.cancel()
        decideWebSearch(false)
        decideConnectorCall(.deny)
        decideMemory(false)
        decideContinue(false)
        decideShortcut(false)
        decideCalendar(false)
        // Persist the visible partial immediately, while the scene is still
        // active. Relaunch marks Responding as interrupted even if iOS suspends
        // us before the asynchronous cancellation cleanup gets to run.
        save()
        if let reason { error = reason }
    }
    func sceneDidChange(_ phase: ScenePhase) {
        scenePhase = phase
        updateIdleTimer()
        if phase == .active {
            checkSharedInbox()
            backgroundAllowance.release()
            // Back in front: the model may use the graphics processor again.
            inference.placement.set(cpuOnly: false)
            continuingInBackground = false
        }
        // Control Center and system prompts temporarily make the scene
        // inactive. They do not mean the user has left the app.
        if phase == .background {
            if publishing {
                // Network-only GitHub publish / CI dispatch has no Metal GPU work.
                // Hold the ~30s iOS background task window so branch pushes and CI
                // dispatches can finish if the user briefly switches apps.
                backgroundAllowance.acquire(name: "KeelGitHubPublish") { [weak self] in
                    self?.leaveForeground()
                }
            } else if running, waitingForShortcut {
                // The Shortcuts app is in front because Keel opened it. The model
                // is idle until it answers, so the reply is kept, whatever the
                // runtime. On iOS 26 the reply's continued task shows the wait;
                // before that iOS just pauses Keel until Shortcuts opens it again.
                // Only llama.cpp may keep its model in the background; the others
                // free their memory and load again for the next step.
                if !generator.canContinueInBackground { unloadModels() } else { inference.placement.set(cpuOnly: true) }
                replyWork?.update(fraction: 0.5, subtitle: "Waiting for Shortcuts…")
            } else if running, applyingEditID == nil, replyWork?.isRunning == true, generator.canContinueInBackground {
                // iOS agreed to keep this reply going. The graphics processor is
                // off limits now, so the model moves to the CPU at its next token.
                inference.placement.set(cpuOnly: true)
                continuingInBackground = true
                reportReplyProgress()
            } else if !running, studioWork?.isRunning == true, generator.canContinueInBackground {
                // The Videos screen is using the model and iOS keeps it going:
                // the CPU, as for a reply, and no unloading under its feet.
                inference.placement.set(cpuOnly: true)
            } else {
                leaveForeground(why: running ? backgroundRefusal : nil)
            }
        }
    }

    /// Why a reply could not carry on after the user left the app, in one
    /// sentence, so a stop on the iPhone says which part said no.
    private var backgroundRefusal: String? {
        guard applyingEditID == nil else { return nil }
        guard let replyWork else {
            if #available(iOS 26.0, *) { return "iOS did not accept background time for this reply." }
            return "Replies carry on in the background from iOS 26."
        }
        guard replyWork.isRunning else { return "iOS had not started background time for this reply yet." }
        guard generator.canContinueInBackground else {
            return "This model is running on MLX or is Apple's model; only llama.cpp models can carry on in the background. For LFM3, turn off Use MLX in Models → Runtime benchmark."
        }
        return nil
    }

    /// Tells iOS how the reply is going, for the Lock Screen and Dynamic Island.
    /// A reply has no known length, so the bar creeps toward full and never arrives.
    private func reportReplyProgress() {
        guard let replyWork else { return }
        let fraction = 1 - exp(-Double(replyPieces) / 600)
        let text = phase.isEmpty ? "Working…" : phase
        replyWork.update(fraction: min(0.97, max(0.02, fraction)),
                         subtitle: continuingInBackground ? "Background · " + text : text)
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = running && scenePhase == .active
    }

    func leaveForeground(why: String? = nil) {
        inference.placement.set(cpuOnly: false)
        continuingInBackground = false
        let ciNote = repository != nil ? " CI already dispatched continues on GitHub; return and check it before continuing." : ""
        stop(reason: applyingEditID == nil ? "On-device work stops when you leave the app." + (why.map { " " + $0 } ?? "") + " Your partial reply is kept." + ciNote :
                "The review check stopped. The proposal is still pending; review it again to apply.")
        unloadModels()
    }
    /// Frees whichever runtime holds a model (llama.cpp, or MLX in an experimental chat).
    func unloadModels() {
        Task { await unloadModelsNow() }
    }

    /// `parking` keeps the chat model's conversation state on disk for the
    /// next step on the same model. Use it for a tool that borrows the memory
    /// (a picture, a video, the search model): the step after the tool then
    /// reads only the new tokens instead of the whole chat again. Every other
    /// unload drops the state.
    func unloadModelsNow(parking: Bool = false) async {
        if parking { await inference.park() } else { await inference.unload() }
        await (generator as? RuntimeRouter)?.mlx.unload()
        await recallIndex.unload()
    }

    /// Persist the chat identity before the system stores a reminder for it.
    func prepareForScheduling(_ id: UUID) -> Bool {
        guard !running, !unreadable, activeTaskID == id else { return false }
        return save()
    }

    /// Starts an empty chat, in `app` when one is given.
    @discardableResult
    func newChat(app: AppPreset? = nil, project: ChatProject? = nil) -> Bool {
        guard !running, !unreadable, save() else { return false }
        contextMeter = ContextMeter(usedTokens: 0, contextSize: 0, thermal: Self.currentThermalLevel())
        let mode = app == nil ? lastMode : nil
        // Reuse an untouched chat with the same setup, so tapping New chat
        // never piles up empty "New chat" rows.
        if let empty = tasks.first(where: { $0.messages.isEmpty && $0.repository == nil && $0.app == app
                                            && $0.mode == mode && $0.projectID == project?.id }) {
            var archive = currentArchive(); archive.activeID = empty.id
            return commit(archive)
        }
        guard tasks.count < 200 else { error = "You have 200 chats. Delete one before starting another."; return false }
        let task = SavedTask(app: app, mode: mode, projectID: project?.id)
        var archive = currentArchive(); archive.tasks.append(task); archive.activeID = task.id
        return commit(archive)
    }

    @discardableResult
    func selectTask(_ id: UUID) -> Bool {
        guard !running, !unreadable, tasks.contains(where: { $0.id == id }), save() else { return false }
        var archive = currentArchive(); archive.activeID = id
        return commit(archive)
    }

    @discardableResult
    func renameTask(_ id: UUID, title: String) -> Bool {
        guard !running, !unreadable else { return false }
        let title = title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !title.isEmpty, title.count <= 80 else { error = "Use a task name from 1 to 80 characters."; return false }
        guard save(), let index = tasks.firstIndex(where: { $0.id == id }) else { return false }
        var archive = currentArchive(); archive.tasks[index].title = title; archive.tasks[index].automaticTitle = false
        return commit(archive)
    }

    // MARK: Projects

    private func saveProjects(_ list: [ChatProject]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: projectsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(list).write(to: projectsURL, options: [.atomic, .completeFileProtection])
            Self.excludeFromBackup(projectsURL)
            projects = list
            return true
        } catch {
            self.error = "Your projects could not be saved on this device."
            return false
        }
    }

    /// Makes a project and opens a new chat in it.
    @discardableResult
    func createProject(name: String) -> ChatProject? {
        guard !running, !unreadable else { return nil }
        guard projects.count < ChatProject.maxProjects else { error = ChatProject.Problem.tooManyProjects.localizedDescription; return nil }
        do {
            let project = try ChatProject(name: name)
            guard saveProjects(projects + [project]), newChat(project: project) else { return nil }
            return project
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// Applies a change to one project and saves. Files and instructions
    /// reach every chat of the project from its next message.
    @discardableResult
    func updateProject(_ id: UUID, _ change: (inout ChatProject) throws -> Void) -> Bool {
        guard !running, !unreadable, let index = projects.firstIndex(where: { $0.id == id }) else { return false }
        var list = projects
        do { try change(&list[index]) } catch { self.error = error.localizedDescription; return false }
        error = nil
        return saveProjects(list)
    }

    func renameProject(_ id: UUID, name: String) -> Bool {
        updateProject(id) { $0.name = try ChatProject.cleanName(name) }
    }

    func chats(in project: ChatProject) -> [SavedTask] {
        tasks.filter { $0.projectID == project.id }.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Deletes the project and its files. Its chats are kept as plain chats.
    @discardableResult
    func deleteProject(_ id: UUID) -> Bool {
        guard !running, !unreadable, projects.contains(where: { $0.id == id }), save() else { return false }
        var archive = currentArchive()
        for index in archive.tasks.indices where archive.tasks[index].projectID == id { archive.tasks[index].projectID = nil }
        guard commit(archive) else { return false }
        return saveProjects(projects.filter { $0.id != id })
    }

    /// Moves a plain chat into a project, or out of one with nil.
    @discardableResult
    func moveTask(_ taskID: UUID, to project: ChatProject?) -> Bool {
        guard !running, !unreadable, let index = tasks.firstIndex(where: { $0.id == taskID }), save() else { return false }
        guard tasks[index].repository == nil else { error = "A repository chat cannot join a project."; return false }
        var archive = currentArchive(); archive.tasks[index].projectID = project?.id
        return commit(archive)
    }

    @discardableResult
    func deleteTask(_ id: UUID) -> Bool {
        guard !running, !unreadable, tasks.contains(where: { $0.id == id }), save() else { return false }
        var archive = currentArchive()
        let removed = archive.tasks.first { $0.id == id }?.messages.flatMap { $0.attachments ?? [] } ?? []
        archive.tasks.removeAll { $0.id == id }
        if archive.tasks.isEmpty { archive = SavedTasks() }
        else if archive.activeID == id {
            archive.activeID = archive.tasks.max(by: { $0.updatedAt < $1.updatedAt })!.id
        }
        guard commit(archive) else { return false }
        let retained = archive.tasks.flatMap(\.messages).flatMap { $0.attachments ?? [] }
        discardAttachmentMedia(removed, retaining: retained)
        ImageRuntime.prune(keeping: Set(archive.tasks.flatMap(\.messages).compactMap(\.image)))
        // Videos made on the Videos screen belong to no chat; keep them too.
        ShortVideoStore.prune(keeping: Set(archive.tasks.flatMap(\.messages).compactMap(\.video)).union(VideoGallery.savedVideoNames()))
        TaskWorkspaceStore.remove(task: id, in: workspaceDirectory)
        return true
    }

    /// The Videos screen's script: one plain request to the chat model, no
    /// tools, then the model is unloaded so the narration voice has the memory.
    /// A reply without a line for every photo is tried once more, greedily.
    func writeVideoScript(description: String, photoCount: Int, photoNotes: [String] = [], previous: [VideoScript.Line] = [],
                          change: String? = nil, preset: StudioPreset? = nil, model: LocalModel, path: URL,
                          cancellation: InferenceCancellation) async throws -> [VideoScript.Line] {
        let parts = try VideoScript.prompt(description: description, photoCount: photoCount, photoNotes: photoNotes,
                                           previous: previous, change: change, preset: preset)
        let prompt = LocalInference.prompt([ChatMessage(role: "user", text: parts.user)], system: parts.system, model: model, thinking: false)
        var lines: [VideoScript.Line]?
        var lastProblem: Error = VideoScript.Problem.script
        do {
            for greedy in [false, true] where lines == nil {
                var request = LocalGenerationRequest(path: path.path, prompt: prompt, limit: VideoScript.replyTokens(photoCount: photoCount),
                                                     contextSize: effectiveContextSize(for: model), model: model)
                request.greedy = greedy
                let output = ScriptText()
                _ = try await generator.generate(request, cancellation: cancellation, onPrefill: { _, _ in }) { output.append($0) }
                do {
                    let briefText = ([description, change ?? ""] + photoNotes).joined(separator: " ")
                    lines = try VideoScript.parse(output.value, photoCount: photoCount, brief: briefText)
                } catch { lastProblem = error }
            }
        } catch {
            await unloadModelsNow()
            throw error
        }
        // Waited for, not just started: the voice loads right after this.
        await unloadModelsNow()
        guard let lines else { throw lastProblem }
        return lines
    }

    /// One plain reply from the chat model, no tools (the Carousels screen's
    /// slide text). The model is unloaded afterwards, waited for.
    func writePlainReply(system: String, user: String, limit: Int, model: LocalModel, path: URL,
                         cancellation: InferenceCancellation) async throws -> String {
        let prompt = LocalInference.prompt([ChatMessage(role: "user", text: user)], system: system, model: model, thinking: false)
        let output = ScriptText()
        do {
            _ = try await generator.generate(LocalGenerationRequest(path: path.path, prompt: prompt, limit: limit,
                                                                    contextSize: effectiveContextSize(for: model), model: model),
                                             cancellation: cancellation, onPrefill: { _, _ in }) { output.append($0) }
        } catch {
            await unloadModelsNow()
            throw error
        }
        await unloadModelsNow()
        return output.value
    }

    /// Every source a short-video storyboard may name in this chat: generated
    /// pictures under the name the model gave them, then photos under unique
    /// names in the order they were attached (`photo.jpg`, `photo-2.jpg`).
    func shortVideoMedia() -> ShortVideoMediaIndex {
        var index = ShortVideoMediaIndex()
        var taken = Set<String>()
        let prefix = "Make an image · "
        for message in messages {
            guard let picture = message.image else { continue }
            let asked = message.activity.flatMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil } ?? ""
            let path = ShortVideoMediaIndex.storyboardPath(fromGeneratedPath: asked, unique: picture)
            index.register(path: path, fileURL: ImageRuntime.url(picture))
            taken.insert(path.lowercased())
        }
        let attachments = messages.flatMap { $0.attachments ?? [] }
        let photos = attachments.filter { $0.source == .photo && $0.imageID != nil }
        for (photo, name) in zip(photos, ShortVideoMediaIndex.photoNames(photos.map(\.filename), taken: taken)) {
            guard let id = photo.imageID else { continue }
            index.register(path: name, fileURL: PhotoAttachment.storageDirectory.appendingPathComponent(id.uuidString + ".jpg"))
        }
        for attachment in attachments where attachment.source == .video {
            let url = ClipAttachment.clipURL(for: attachment)
            if FileManager.default.fileExists(atPath: url.path) {
                index.register(path: AttachmentPromptFormatter.clipReference(attachment), fileURL: url)
            }
        }
        return index
    }

    /// The draft screen's data for a video this chat made, or nil when its
    /// files are gone.
    func shortVideoDraft(for name: String) -> ShortVideoDraft? {
        guard FileManager.default.fileExists(atPath: ShortVideoStore.url(name).path),
              let manifest = ShortVideoStore.manifest(for: name) else { return nil }
        let media = shortVideoMedia()
        let plan = manifest.plan
        return ShortVideoDraft(video: ShortVideoStore.url(name), plan: plan,
                               voiceLabel: NarrationVoiceChoice.draftLabel(id: manifest.voice, appleVoices: AppleVoices.offered()),
                               pictures: plan.clips.map {
                                   SharedInbox.isMovieFilename($0.imagePath)
                                       ? ShortVideoStore.url(name) : media.entry(for: $0.imagePath)?.fileURL
                               })
    }

    func discardPendingMedia(_ attachments: [Attachment]) {
        let saved = tasks.flatMap(\.messages) + messages
        discardAttachmentMedia(attachments, retaining: saved.flatMap { $0.attachments ?? [] })
    }

    private func discardAttachmentMedia(_ removed: [Attachment], retaining saved: [Attachment]) {
        PhotoAttachment.discard(removed, retaining: Set(saved.compactMap(\.imageID)))
        ClipAttachment.discard(removed, retaining: Set(saved.map(\.id)))
    }

    // MARK: Backup

    /// Everything a backup file holds, read off the main actor: photos are files.
    func makeBackup(photoDirectory: URL? = nil) async throws -> ChatBackup.File {
        guard !running else { throw ChatBackup.Problem.busy }
        guard !unreadable else { throw RepositoryAgentError.storage }
        let (tasks, projects, facts, instructions) = (self.tasks, self.projects, memory.facts, customInstructions)
        let folder = photoDirectory ?? PhotoAttachment.storageDirectory
        return try await Task.detached(priority: .userInitiated) {
            try ChatBackup.make(tasks: tasks, projects: projects, facts: facts, instructions: instructions) { id in
                try? Data(contentsOf: folder.appendingPathComponent(id.uuidString + ".jpg"))
            }
        }.value
    }

    /// Adds what the backup has and this device does not. Nothing already here
    /// is changed or removed, so restoring the same file twice is harmless.
    func restore(_ backup: ChatBackup, photoDirectory: URL? = nil) throws -> ChatBackup.Restored {
        guard !running else { throw ChatBackup.Problem.busy }
        guard !unreadable, save() else { throw RepositoryAgentError.storage }
        let plan = backup.plan(tasks: tasks, projects: projects, memory: memory, instructions: customInstructions)
        let folder = photoDirectory ?? PhotoAttachment.storageDirectory
        var written: [URL] = []
        let before = projects
        do {
            if !plan.photos.isEmpty {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                Self.excludeFromBackup(folder)
            }
            for (id, data) in plan.photos {
                let file = folder.appendingPathComponent(id.uuidString + ".jpg")
                guard !FileManager.default.fileExists(atPath: file.path) else { continue }
                written.append(file)
                try data.write(to: file, options: [.atomic, .completeFileProtection])
            }
            if !plan.projects.isEmpty, !saveProjects(projects + plan.projects) { throw ChatBackup.Problem.notSaved }
            if !plan.tasks.isEmpty {
                var archive = currentArchive(); archive.tasks += plan.tasks
                guard commit(archive) else { throw ChatBackup.Problem.notSaved }
            }
        } catch {
            for file in written { try? FileManager.default.removeItem(at: file) }
            if projects != before { _ = saveProjects(before) }
            throw ChatBackup.Problem.notSaved
        }
        var restored = plan.restored
        if restored.facts > 0, !saveMemory(plan.memory) { restored.facts = 0; restored.settingsFailed = true }
        if let text = plan.instructions, !saveCustomInstructions(text) { restored.instructions = false; restored.settingsFailed = true }
        return restored
    }

    // Only the explicit reset UI uses this. Preserve unreadable bytes in a
    // protected sibling before replacing the archive; never silently erase them.
    @discardableResult
    func resetUnreadableStorage() -> Bool {
        guard !running, unreadable else { return false }
        do {
            let backup = transcript.deletingLastPathComponent().appendingPathComponent("unreadable-tasks-\(UUID().uuidString).json")
            try Data(contentsOf: transcript).write(to: backup, options: [.atomic, .completeFileProtection])
            var url = backup; var values = URLResourceValues(); values.isExcludedFromBackup = true
            try url.setResourceValues(values)
            let archive = SavedTasks(); try archive.write(to: transcript)
            try? FileManager.default.removeItem(at: workspaceDirectory)
            storageUnreadable = false; activate(archive); error = nil
            return true
        } catch { self.error = "Saved tasks could not be reset safely. Your original file was kept."; return false }
    }

    private func resetDirector() {
        directorSession = nil
        directorBinding = nil
        directorMode = false
    }

    private func currentArchive() -> SavedTasks {
        var archive = SavedTasks(); archive.tasks = tasks; archive.activeID = activeTaskID
        return archive
    }
    private func activate(_ archive: SavedTasks) {
        let task = archive.tasks.first(where: { $0.id == archive.activeID })!
        let mode = task.repository != nil && task.editProposalsEnabled == true
        if activeTaskID != task.id || repository != task.repository || directorMode != mode { resetDirector() }
        if activeTaskID != task.id { sharedSocialVideoURL = nil }
        tasks = archive.tasks; activeTaskID = archive.activeID
        messages = task.messages; repository = task.repository
        publishState = task.publish; publishWorkflows = []; publishLogs = nil
        directorMode = mode
        thinkingEnabled = task.thinkingEnabled == true
        chatMode = ChatMode.resolve(saved: task.mode, app: task.app != nil, repository: task.repository != nil)
        let validIDs = Set(connectors.map(\.id))
        enabledConnectorIDs = (task.enabledConnectorIDs ?? []).filter { validIDs.contains($0) }
    }
    private func commit(_ archive: SavedTasks) -> Bool {
        guard archiveWriter.writeNow(archive) else {
            self.error = "Your tasks could not be saved on this device."
            return false
        }
        activate(archive); error = nil
        return true
    }

    private func archiveForCurrentTask() -> SavedTasks? {
        guard !unreadable, let index = tasks.firstIndex(where: { $0.id == activeTaskID }) else { return nil }
        var archive = currentArchive()
        archive.tasks[index].messages = messages; archive.tasks[index].repository = repository
        archive.tasks[index].publish = publishState
        archive.tasks[index].editProposalsEnabled = directorMode
        archive.tasks[index].thinkingEnabled = thinkingEnabled
        archive.tasks[index].enabledConnectorIDs = enabledConnectorIDs.isEmpty ? nil : enabledConnectorIDs
        archive.tasks[index].updatedAt = Date()
        if archive.tasks[index].automaticTitle, archive.tasks[index].titledByModel != true { archive.tasks[index].title = SavedTask.title(for: messages) }
        return archive
    }

    @discardableResult
    private func save() -> Bool {
        guard let archive = archiveForCurrentTask() else { return false }
        guard archiveWriter.writeNow(archive) else {
            self.error = "Your tasks could not be saved on this device."
            return false
        }
        tasks = archive.tasks
        return true
    }

    // Streaming progress is checkpointed off the main actor. The final save()
    // waits for any in-flight checkpoint, so an older snapshot cannot win.
    private func saveCheckpoint() {
        guard let archive = archiveForCurrentTask() else { return }
        archiveWriter.writeCheckpoint(archive)
    }

    func flushPersistence() {
        guard let archive = archiveForCurrentTask() else { return }
        archiveWriter.writeNow(archive)
    }
}

private final class LocalThermalFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func trip() { lock.lock(); flag = true; lock.unlock() }
    var tripped: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}

private final class LocalTimestampBox: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date?
    func markIfUnset() {
        lock.lock()
        if date == nil { date = Date() }
        lock.unlock()
    }
    var elapsedSinceMark: TimeInterval? {
        lock.lock(); defer { lock.unlock() }
        return date.map { Date().timeIntervalSince($0) }
    }
}

/// Coalesces high-frequency streaming token updates (~36–41 Hz) to ~15 Hz so
/// SwiftUI does not re-render and re-parse Markdown on every token, while
/// flushing immediately on the first visible chunk and after a short trailing
/// delay whenever generation pauses mid-stream.
@MainActor
private final class StreamThrottler {
    private let interval: TimeInterval
    private var lastFlush: TimeInterval = 0
    private var pendingText: String?
    private var pendingTask: Task<Void, Never>?
    var lastCheckpoint = Date()

    init(interval: TimeInterval = 1.0 / 15.0) {
        self.interval = interval
    }

    func submit(_ text: String, flush: @escaping @MainActor (String) -> Void) {
        let now = ProcessInfo.processInfo.systemUptime
        if lastFlush == 0 || now - lastFlush >= interval {
            flushNow(text, flush: flush)
            return
        }
        pendingText = text
        if pendingTask == nil {
            let delay = UInt64(max(0.01, interval - (now - lastFlush)) * 1_000_000_000)
            pendingTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled, let self, let latest = self.pendingText else { return }
                self.flushNow(latest, flush: flush)
            }
        }
    }

    func cancel() {
        pendingTask?.cancel()
        pendingTask = nil
        pendingText = nil
    }

    private func flushNow(_ text: String, flush: @MainActor (String) -> Void) {
        pendingTask?.cancel()
        pendingTask = nil
        pendingText = nil
        lastFlush = ProcessInfo.processInfo.systemUptime
        flush(text)
    }
}

/// Collects a streamed reply from the model's thread.
private final class ScriptText: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    var value: String { lock.withLock { text } }
    func append(_ more: String) { lock.withLock { text += more } }
}
