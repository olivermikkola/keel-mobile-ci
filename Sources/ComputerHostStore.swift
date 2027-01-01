import Foundation
import Security
import SwiftUI
#if canImport(KeelHarness)
import KeelHarness
#endif

/// Keychain storage for the QR-paired computer's bearer token and pinned TLS fingerprint.
enum ComputerHostKeychain {
    private static let tokenService = "com.olivermikkola.keelmobile.computerhost.token"
    private static let fpService = "com.olivermikkola.keelmobile.computerhost.fingerprint"
    private static let account = "primary"

    private static func query(service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func load(service: String) -> String? {
        var req = query(service: service)
        req[kSecReturnData as String] = true
        req[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(req as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func save(_ value: String, service: String) throws {
        let attrs: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let lookup = query(service: service)
        let status = SecItemUpdate(lookup as CFDictionary, attrs as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else {
            throw NSError(domain: "ComputerHostKeychain", code: Int(status))
        }
        let addStatus = SecItemAdd(lookup.merging(attrs) { _, new in new } as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw NSError(domain: "ComputerHostKeychain", code: Int(addStatus))
        }
    }

    private static func remove(service: String) {
        _ = SecItemDelete(query(service: service) as CFDictionary)
    }

    static func loadSecret() -> (token: String, fingerprint: String)? {
        guard let token = load(service: tokenService), !token.isEmpty,
              let fp = load(service: fpService), fp.count == 64 else { return nil }
        return (token, fp)
    }

    static func saveSecret(token: String, fingerprint: String) throws {
        try save(token, service: tokenService)
        try save(fingerprint.lowercased(), service: fpService)
    }

    static func clear() {
        remove(service: tokenService)
        remove(service: fpService)
    }
}

/// Manages a QR-paired Keel Desktop host completely independently of on-device `LocalChat`,
/// so heavy computer threads run in parallel while the iPhone stays free for local tiny-model work.
@MainActor
final class ComputerHostStore: ObservableObject {
    private static let profileKey = "keel.computerHostProfile.v1"
    private static let lastSeenKey = "keel.computerHostLastSeen.v1"
    private static let awayKey = "keel.computerHostAway.v1"
    private static let notifiesKey = "keel.computerHostNotifies.v1"
    private static let toldKey = "keel.computerHostTold.v1"

    @Published private(set) var profile: SavedComputerProfile?
    @Published private(set) var info: ComputerHostInfo?
    @Published private(set) var threads: [ComputerThreadSummary] = []
    @Published private(set) var activeThread: ComputerThreadDetail?
    @Published private(set) var schedules: [ComputerSchedule] = []
    /// Folders a Work/Code chat may use; empty on older Keel Desktop.
    @Published private(set) var folders: [ComputerFolder] = []
    /// Folder picked for the next new Work/Code chat (`nil` = computer's default).
    @Published var nextChatFolder: String?
    @Published private(set) var streamingText = ""
    @Published private(set) var streamingThinking = ""
    /// "starting_model" while the desktop is loading/waking its model.
    @Published private(set) var phase: String?
    /// True while the event stream is recovering from a dropped connection.
    @Published private(set) var reconnecting = false
    /// True while an active SSE stream is attached for the open thread.
    @Published private(set) var streaming = false
    /// True between tapping Send and the host accepting the turn.
    @Published private(set) var sending = false
    /// The user's message shown immediately, before the host replies.
    @Published private(set) var pendingPrompt: String?
    /// Tool calls in the open session, oldest first: what the computer is
    /// doing, rather than the single label this used to be.
    @Published private(set) var activity: [ComputerActivityRow] = []
    private var activitySeq = 0
    @Published private(set) var busy = false
    @Published private(set) var online = false
    /// Last successful contact with the computer, kept across launches so the
    /// menu can say "Asleep · 12m" instead of a bare "Offline".
    @Published private(set) var lastSeen: UInt64?
    @Published var error: String?
    /// Set by the sidebar's "See all N sessions" button so the cockpit opens its
    /// session picker sheet immediately on appear.
    var openSessionListOnAppear = false

    private var client: ComputerHostClient?
    private var streamTask: Task<Void, Never>?
    private var lastSeq: UInt64 = 0
    private var openThreadGeneration = 0
    /// The last send that did not get a clear answer, so retrying the same
    /// prompt reuses its request id instead of running twice.
    private var lastSendAttempt: (threadID: String, prompt: String, requestID: String)?
    /// What changed on the computer while the app was closed, until it is read.
    @Published private(set) var awayDigest: ComputerAwayDigest?
    /// Kept across launches, because iOS often ends an app that was left.
    private var awaySnapshot: ComputerAwaySnapshot?
    /// True until the app is first on screen: iOS can also start it in the
    /// background, and news read there must still be shown later.
    private var inBackground = true
    /// Whether the phone checks on the computer while the app is closed.
    @Published private(set) var notifies = UserDefaults.standard.bool(forKey: ComputerHostStore.notifiesKey)
    /// Simulator UI-test seed; never refreshes, because there is no host.
    private var usesFixture = false

    var isPaired: Bool { profile != nil }

    var pendingApprovalCount: Int {
        threads.reduce(0) { $0 + $1.pending_approvals }
    }

    var activeTurnCount: Int {
        threads.filter { $0.status == "running" || $0.status == "waiting_approval" }.count
    }

    var displayName: String {
        info?.host_name ?? profile?.hostName ?? "My Computer"
    }

    var modelLabel: String {
        if let name = info?.model_name, !name.isEmpty { return name }
        return online ? "Connected" : "Offline"
    }

    /// One line for the cockpit: sending, loading the model, or reconnecting.
    var turnStatusLine: String? {
        ComputerTurnStatus.statusLine(
            phase: phase,
            reconnecting: reconnecting,
            sending: sending,
            hostName: displayName,
            modelName: modelLabel
        )
    }

    var visiblePhase: String? {
        ComputerTurnStatus.visiblePhase(phase)
    }

    /// The menu's session rows, already ordered needs-you → failed → running →
    /// idle. Formatting and ordering live in `ComputerSessions` so they are
    /// tested without a simulator.
    var sessionRows: [ComputerSessionRow] {
        ComputerSessions.rows(from: threads, now: Self.unixNow)
    }

    var waitingSessionCount: Int {
        sessionRows.filter(\.needsYou).count
    }

    var machineStateLine: String {
        ComputerSessions.stateLine(
            online: online,
            lastSeen: lastSeen,
            now: Self.unixNow,
            sessions: threads.count,
            waiting: waitingSessionCount
        )
    }

    private static var unixNow: UInt64 { UInt64(Date().timeIntervalSince1970) }

    private func markSeen() {
        let now = Self.unixNow
        lastSeen = now
        UserDefaults.standard.set(Int(now), forKey: Self.lastSeenKey)
    }

    init() {
        if let saved = UserDefaults.standard.object(forKey: Self.lastSeenKey) as? NSNumber {
            lastSeen = saved.uint64Value
        }
        #if DEBUG && targetEnvironment(simulator)
        if let seed = ComputerDecisionUITestFixture.seed() {
            usesFixture = true
            profile = seed.profile
            info = seed.info
            threads = seed.threads
            activeThread = seed.detail
            activity = seed.activity
            awayDigest = seed.away
            online = true
            return
        }
        if let seed = ComputerSessionsUITestFixture.seed() {
            usesFixture = true
            profile = seed.profile
            info = seed.info
            threads = seed.threads
            lastSeen = seed.lastSeen
            online = true
            return
        }
        #endif
        awaySnapshot = UserDefaults.standard.data(forKey: Self.awayKey)
            .flatMap { try? JSONDecoder().decode(ComputerAwaySnapshot.self, from: $0) }
        restoreSavedPairing()
    }

    /// Turns the checks on or off. Turning on asks for permission to notify.
    func setNotifies(_ on: Bool) async {
        if on, !(await TaskNotifications.shared.requestPermission()) {
            error = "Allow notifications for Keel in Settings first."
            return
        }
        notifies = on
        UserDefaults.standard.set(on, forKey: Self.notifiesKey)
        if !on {
            ComputerNotice.cancelCheck()
            TaskNotifications.shared.clearComputerNotice()
        }
    }

    /// Runs when iOS gives the closed app a moment. It only reads the list of
    /// sessions, and tells about the same news once. The snapshot stays, so the
    /// line is also there when the app is opened.
    func checkWhileAway() async {
        guard notifies, isPaired, !usesFixture else { return }
        ComputerNotice.requestCheck()
        guard let client, let snapshot = awaySnapshot,
              let list = try? await client.listThreads(), inBackground,
              let digest = ComputerAway.digest(since: snapshot, threads: list, word: AppText.local),
              digest.line != UserDefaults.standard.string(forKey: Self.toldKey) else { return }
        UserDefaults.standard.set(digest.line, forKey: Self.toldKey)
        await TaskNotifications.shared.tell(hostName: displayName, digest: digest)
    }

    private func leave() {
        // A start in the background has no news to compare with later.
        guard !inBackground else { return }
        inBackground = true
        guard isPaired, !usesFixture else { return }
        UserDefaults.standard.removeObject(forKey: Self.toldKey)
        if notifies { ComputerNotice.requestCheck() }
        // The computer hasn't answered since last time: keep comparing with then.
        guard awaySnapshot == nil else { return }
        let snapshot = ComputerAwaySnapshot(threads: threads, now: Self.unixNow)
        awaySnapshot = snapshot
        awayDigest = nil
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: Self.awayKey)
        }
    }

    private func forgetAway() {
        awaySnapshot = nil
        awayDigest = nil
        UserDefaults.standard.removeObject(forKey: Self.awayKey)
    }

    func dismissAwayDigest() { awayDigest = nil }

    private func restoreSavedPairing() {
        guard let data = UserDefaults.standard.data(forKey: Self.profileKey),
              let saved = try? JSONDecoder().decode(SavedComputerProfile.self, from: data),
              let secret = ComputerHostKeychain.loadSecret() else {
            return
        }
        profile = saved
        client = try? ComputerHostClient(
            urls: saved.orderedURLs,
            fingerprint: secret.fingerprint,
            token: secret.token
        )
        Task { await refresh(silent: true) }
    }

    func pair(rawURI: String) async -> Bool {
        error = nil
        busy = true
        defer { busy = false }
        do {
            let bundle = try ComputerPairingBundle.parse(rawURI)
            let candidate = try ComputerHostClient(
                urls: bundle.urls,
                fingerprint: bundle.fingerprint,
                token: bundle.token,
                timeoutSeconds: 8
            )
            let fetchedInfo = try await candidate.info()
            try ComputerHostKeychain.saveSecret(token: bundle.token, fingerprint: bundle.fingerprint)
            let saved = SavedComputerProfile(
                hostName: fetchedInfo.host_name.isEmpty ? bundle.hostName : fetchedInfo.host_name,
                urls: bundle.urls,
                preferredURL: candidate.currentBaseURL
            )
            if let encoded = try? JSONEncoder().encode(saved) {
                UserDefaults.standard.set(encoded, forKey: Self.profileKey)
            }
            // Clear any previous computer's session & stream state before switching hosts.
            forgetAway()
            streamTask?.cancel()
            streamTask = nil
            streaming = false
            activeThread = nil
            threads = []
            schedules = []
            folders = []
            nextChatFolder = nil
            streamingText = ""
            streamingThinking = ""
            phase = nil
            reconnecting = false
            pendingPrompt = nil
            lastSendAttempt = nil
            activity = []
            activitySeq = 0
            lastSeq = 0

            profile = saved
            // The pairing probe uses a short timeout; day-to-day requests get the normal one.
            client = (try? ComputerHostClient(
                urls: saved.orderedURLs,
                fingerprint: bundle.fingerprint,
                token: bundle.token
            )) ?? candidate
            info = fetchedInfo
            online = true
            markSeen()
            await refreshCollections()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func forget() {
        streamTask?.cancel()
        streamTask = nil
        streaming = false
        ComputerHostKeychain.clear()
        UserDefaults.standard.removeObject(forKey: Self.profileKey)
        profile = nil
        client = nil
        info = nil
        threads = []
        activeThread = nil
        schedules = []
        folders = []
        nextChatFolder = nil
        streamingText = ""
        streamingThinking = ""
        phase = nil
        reconnecting = false
        sending = false
        pendingPrompt = nil
        lastSendAttempt = nil
        activity = []
        activitySeq = 0
        forgetAway()
        if notifies {
            ComputerNotice.cancelCheck()
            TaskNotifications.shared.clearComputerNotice()
        }
        online = false
        lastSeen = nil
        UserDefaults.standard.removeObject(forKey: Self.lastSeenKey)
        error = nil
    }

    func refresh(silent: Bool = false) async {
        if usesFixture { return }
        guard let client else {
            online = false
            return
        }
        if !silent { error = nil }
        do {
            let fetched = try await client.info()
            info = fetched
            online = true
            markSeen()
            if var saved = profile, saved.preferredURL != client.currentBaseURL {
                saved.preferredURL = client.currentBaseURL
                profile = saved
                if let encoded = try? JSONEncoder().encode(saved) {
                    UserDefaults.standard.set(encoded, forKey: Self.profileKey)
                }
            }
            await refreshCollections()
        } catch {
            online = false
            if !silent { self.error = error.localizedDescription }
        }
    }

    private func refreshCollections() async {
        guard let client else { return }
        if let list = try? await client.listThreads() {
            threads = list
            // Only news the person can see now: a late answer that arrives while
            // the app is leaving would use up the snapshot.
            if !inBackground, let snapshot = awaySnapshot {
                forgetAway()
                awayDigest = ComputerAway.digest(since: snapshot, threads: list, word: AppText.local)
            }
        }
        if let scheds = try? await client.listSchedules() {
            schedules = scheds
        }
        // Older Keel Desktop has no folder list (404): the picker stays hidden.
        folders = (try? await client.listFolders()) ?? []
    }

    /// The folder the header shows for the open chat, or for the next new one.
    func currentFolder(newChatPreset: String) -> String? {
        ComputerFolderChoice.current(
            threadPreset: activeThread?.app_preset,
            threadFolder: activeThread?.workspace_path,
            newChatPreset: newChatPreset,
            picked: nextChatFolder,
            folders: folders
        )
    }

    /// Use `folder` for the open Work/Code chat (if any) and for new chats after it.
    func chooseFolder(_ folder: ComputerFolder) async {
        nextChatFolder = folder.path
        guard let thread = activeThread, thread.app_preset != "chat" else { return }
        guard let client else {
            error = ComputerHostError.notPaired.localizedDescription
            return
        }
        error = nil
        do {
            activeThread = try await client.setThreadFolder(threadID: thread.id, path: folder.path)
            await refreshCollections()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func createThread(preset: String = "chat", title: String? = nil) async -> ComputerThreadDetail? {
        guard let client else {
            error = ComputerHostError.notPaired.localizedDescription
            return nil
        }
        error = nil
        do {
            let folder = ComputerFolderChoice.current(
                threadPreset: nil,
                threadFolder: nil,
                newChatPreset: preset,
                picked: nextChatFolder,
                folders: folders
            )
            let created = try await client.createThread(title: title, appPreset: preset, workspacePath: folder)
            activeThread = created
            streamingText = ""
            streamingThinking = ""
            phase = created.phase
            reconnecting = false
            activity = []
            activitySeq = 0
            lastSeq = created.latest_seq
            await refreshCollections()
            return created
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func openThread(id: String) async {
        #if DEBUG && targetEnvironment(simulator)
        if usesFixture {
            // Seed the open session from the recorded summary so the row's
            // destination can be checked without a host.
            if let summary = threads.first(where: { $0.id == id }) {
                activeThread = ComputerThreadDetail(
                    id: summary.id, title: summary.title, app_preset: summary.app_preset,
                    workspace_path: summary.workspace_path, status: summary.status,
                    messages: [], staged_edits: [], pending_approvals: [],
                    latest_seq: 0, error: nil, updated_at: summary.updated_at
                )
            }
            return
        }
        #endif
        guard let client else { return }
        awayDigest = nil
        openThreadGeneration += 1
        let generation = openThreadGeneration
        streamTask?.cancel()
        streamTask = nil
        streaming = false
        error = nil
        streamingText = ""
        streamingThinking = ""
        phase = nil
        reconnecting = false
        activity = []
        activitySeq = 0
        do {
            let detail = try await client.threadDetail(id: id)
            guard openThreadGeneration == generation else { return }
            activeThread = detail
            phase = ComputerTurnStatus.visiblePhase(detail.phase)
            // New hosts say where the current turn's events start, so replaying
            // it never repeats older turns. Older hosts get only new frames
            // (their event log was not scoped to a turn).
            let afterSeq = detail.turn_start_seq ?? detail.latest_seq
            lastSeq = afterSeq
            if ComputerTurnStatus.isActive(detail.status) {
                attachEventStream(
                    threadID: detail.id,
                    afterSeq: afterSeq,
                    turnID: detail.turn_id
                )
            } else {
                activity = ComputerActivity.saved(detail.messages)
            }
        } catch {
            guard openThreadGeneration == generation else { return }
            self.error = error.localizedDescription
        }
    }

    @discardableResult
    func send(prompt: String, preset: String = "chat", enableThinking: Bool = false) async -> Bool {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !sending else { return false }
        guard let client else {
            error = ComputerHostError.notPaired.localizedDescription
            return false
        }
        error = nil
        sending = true
        pendingPrompt = trimmed
        defer { sending = false }
        var thread = activeThread
        if thread == nil {
            thread = await createThread(preset: preset)
        }
        guard let target = thread else {
            pendingPrompt = nil
            return false
        }
        streamingText = ""
        streamingThinking = ""
        phase = nil
        reconnecting = false
        activity = []
        activitySeq = 0
        let requestID: String
        if let last = lastSendAttempt, last.threadID == target.id, last.prompt == trimmed {
            requestID = last.requestID
        } else {
            requestID = UUID().uuidString
            lastSendAttempt = (target.id, trimmed, requestID)
        }
        do {
            let reply = try await client.sendMessage(
                threadID: target.id,
                prompt: trimmed,
                enableThinking: enableThinking,
                requestID: requestID,
                idempotent: supportsRequestIDDedup
            )
            lastSendAttempt = nil
            if let refreshed = try? await client.threadDetail(id: target.id) {
                activeThread = refreshed
                phase = ComputerTurnStatus.visiblePhase(refreshed.phase)
                pendingPrompt = nil
                let afterSeq = refreshed.turn_start_seq ?? reply.after_seq
                lastSeq = afterSeq
                if ComputerTurnStatus.isActive(refreshed.status) {
                    attachEventStream(
                        threadID: target.id,
                        afterSeq: afterSeq,
                        turnID: refreshed.turn_id ?? reply.turn_id
                    )
                } else {
                    streamingText = ""
                    streamingThinking = ""
                    phase = nil
                }
            } else {
                // Keep the optimistic user bubble until the stream's final
                // detail refresh brings the saved message back.
                lastSeq = reply.after_seq
                attachEventStream(
                    threadID: target.id,
                    afterSeq: reply.after_seq,
                    turnID: reply.turn_id
                )
            }
            await refreshCollections()
            return true
        } catch {
            if let hostError = error as? ComputerHostError, case .http = hostError {
                lastSendAttempt = nil
            }
            pendingPrompt = nil
            self.error = error.localizedDescription
            return false
        }
    }

    func stopActiveTurn() async {
        guard let client, let id = activeThread?.id else { return }
        streamTask?.cancel()
        streamTask = nil
        streaming = false
        reconnecting = false
        do {
            try await client.cancelThread(id: id)
            if let detail = try? await client.threadDetail(id: id) {
                activeThread = detail
                phase = ComputerTurnStatus.visiblePhase(detail.phase)
            }
            streamingText = ""
            streamingThinking = ""
            phase = nil
            pendingPrompt = nil
            activity = []
            activitySeq = 0
            await refreshCollections()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Returns what went wrong, for the screen that asked to show.
    func respondApproval(_ approval: ComputerApproval, decision: String) async -> String? {
        #if DEBUG && targetEnvironment(simulator)
        if usesFixture {
            activeThread = activeThread.map { ComputerDecisionUITestFixture.answering(approval.id, in: $0) }
            return nil
        }
        #endif
        guard let client, let id = activeThread?.id else {
            return ComputerHostError.notPaired.localizedDescription
        }
        do {
            try await client.respondApproval(threadID: id, approvalID: approval.id, decision: decision)
            if let detail = try? await client.threadDetail(id: id) {
                activeThread = detail
                phase = ComputerTurnStatus.visiblePhase(detail.phase)
            }
            await refreshCollections()
            return nil
        } catch {
            // It may have been answered at the computer: show what waits now.
            await reloadThread(id: id)
            return error.localizedDescription
        }
    }

    /// Why a staged edit can't be applied, discarded or undone right now.
    var editsBlockedReason: String? {
        ComputerReviews.blockedReason(
            status: activeThread?.status,
            turnID: activeThread?.turn_id,
            streaming: streaming,
            hostName: displayName
        )
    }

    /// Applies, discards or undoes exactly the version the person reviewed. Returns what
    /// went wrong, for the review screen to show, or `nil` when it worked.
    func resolveEdit(_ reviewed: ComputerStagedEdit, action: String) async -> String? {
        #if DEBUG && targetEnvironment(simulator)
        if usesFixture {
            activeThread = activeThread.map {
                ComputerDecisionUITestFixture.resolving(reviewed.id, action: action, in: $0)
            }
            return nil
        }
        #endif
        guard let client, let id = activeThread?.id else {
            return ComputerHostError.notPaired.localizedDescription
        }
        do {
            // A later message in the chat can rewrite a waiting edit under the
            // same id, and the computer applies whatever it holds now.
            let latest = try await client.threadDetail(id: id)
            guard activeThread?.id == id else { return "Another session was opened. Nothing was changed." }
            activeThread = latest
            guard latest.staged_edits.first(where: { $0.id == reviewed.id }) == reviewed else {
                return "This change is different now. Look at it again before you decide."
            }
            try await client.resolveEdit(threadID: id, editID: reviewed.id, action: action)
        } catch {
            await reloadThread(id: id)
            return error.localizedDescription
        }
        await reloadThread(id: id)
        await refreshCollections()
        return nil
    }

    /// Applies exactly the versions in `reviewed` with one request. Returns what
    /// went wrong, or `nil` when every one was applied.
    func applyAllEdits(_ reviewed: [ComputerStagedEdit]) async -> String? {
        #if DEBUG && targetEnvironment(simulator)
        if usesFixture {
            for edit in reviewed {
                activeThread = activeThread.map {
                    ComputerDecisionUITestFixture.resolving(edit.id, action: "apply", in: $0)
                }
            }
            return nil
        }
        #endif
        guard let client, let id = activeThread?.id else {
            return ComputerHostError.notPaired.localizedDescription
        }
        let problem: String?
        do {
            let latest = try await client.threadDetail(id: id)
            guard activeThread?.id == id else { return "Another session was opened. Nothing was changed." }
            activeThread = latest
            let unchanged = reviewed.allSatisfy { edit in latest.staged_edits.contains(edit) }
            guard unchanged else {
                return "Some of these changes are different now. Look at them again before you decide."
            }
            let reply = try await client.applyEdits(threadID: id, editIDs: reviewed.map(\.id))
            problem = ComputerReviews.applyAllProblem(reply, in: reviewed)
        } catch {
            problem = error.localizedDescription
        }
        await reloadThread(id: id)
        await refreshCollections()
        return problem
    }

    private func reloadThread(id: String) async {
        guard let detail = try? await client?.threadDetail(id: id), activeThread?.id == id else { return }
        activeThread = detail
        phase = ComputerTurnStatus.visiblePhase(detail.phase)
    }

    func createSchedule(
        name: String,
        prompt: String,
        preset: String = "chat",
        intervalMinutes: UInt64 = 60,
        repeatEnabled: Bool = true,
        watchPath: String? = nil
    ) async -> Bool {
        guard let client else {
            error = ComputerHostError.notPaired.localizedDescription
            return false
        }
        error = nil
        do {
            _ = try await client.createSchedule(
                name: name,
                prompt: prompt,
                appPreset: preset,
                intervalMinutes: intervalMinutes,
                repeatEnabled: repeatEnabled,
                watchPath: watchPath
            )
            await refreshCollections()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func deleteSchedule(id: String) async {
        guard let client else { return }
        do {
            try await client.deleteSchedule(id: id)
            await refreshCollections()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func runScheduleNow(id: String) async -> String? {
        guard let client else { return nil }
        do {
            let tid = try await client.runScheduleNow(id: id)
            await openThread(id: tid)
            await refreshCollections()
            return tid
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// Older Keel Desktop (< 0.8.5) did not deduplicate `request_id`, so only
    /// enable timeout failover retries on hosts known to support it.
    private var supportsRequestIDDedup: Bool {
        guard let info else { return false }
        if info.protocol_version >= 2 { return true }
        let parts = info.desktop_version.split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 3 else { return false }
        if parts[0] != 0 { return parts[0] > 0 }
        if parts[1] != 8 { return parts[1] > 8 }
        return parts[2] >= 5
    }

    /// Called by the root view when the app becomes active again. Refreshes the
    /// session and reattaches a running turn from the last sequence number.
    func sceneDidChange(_ phase: ScenePhase) {
        if phase == .background { leave() }
        guard phase == .active, !usesFixture else { return }
        inBackground = false
        // Started in the background while the phone was locked: the pairing
        // could not be read from Keychain then.
        if profile == nil { restoreSavedPairing() }
        if notifies { TaskNotifications.shared.clearComputerNotice() }
        Task { [weak self] in
            guard let self else { return }
            await self.refresh(silent: true)
            guard !self.sending,
                  let openID = self.activeThread?.id,
                  let client = self.client else { return }
            if let detail = try? await client.threadDetail(id: openID),
               self.activeThread?.id == openID {
                self.activeThread = detail
                self.phase = ComputerTurnStatus.visiblePhase(detail.phase)
                if !ComputerTurnStatus.isActive(detail.status) {
                    self.streamTask?.cancel()
                    self.streamTask = nil
                    self.finishActiveStream(threadID: openID)
                    return
                }
                guard !self.streaming else { return }
                let cursor = max(self.lastSeq, detail.turn_start_seq ?? detail.latest_seq)
                self.attachEventStream(
                    threadID: detail.id,
                    afterSeq: cursor,
                    turnID: detail.turn_id
                )
            }
        }
    }

    private func attachEventStream(threadID: String, afterSeq: UInt64, turnID: String?) {
        #if !os(Linux)
        guard client != nil else { return }
        streamTask?.cancel()
        streaming = true
        streamTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.activeThread?.id == threadID || self.activeThread == nil {
                    self.streaming = false
                }
            }
            var cursor = afterSeq
            var expectedTurn = turnID
            var attempt = 0
            while !Task.isCancelled {
                guard let client = self.client else { return }
                do {
                    var sawTerminal = false
                    for try await frame in client.streamEvents(threadID: threadID, afterSeq: cursor) {
                        if Task.isCancelled { return }
                        cursor = ComputerStreamRule.nextCursor(current: cursor, frameSeq: frame.seq)
                        self.lastSeq = max(self.lastSeq, frame.seq)
                        let frameTurn = ComputerStreamRule.frameTurnID(frame.data)
                        if let frameTurn { expectedTurn = expectedTurn ?? frameTurn }
                        guard ComputerStreamRule.accepts(
                            frameTurnID: frameTurn,
                            expectedTurnID: expectedTurn
                        ) else { continue }
                        attempt = 0
                        if self.reconnecting {
                            self.reconnecting = false
                            self.markSeen()
                        }
                        self.online = true
                        if self.handleFrame(frame, threadID: threadID) {
                            sawTerminal = true
                            break
                        }
                    }
                    if Task.isCancelled { return }
                    guard self.activeThread?.id == threadID else { return }
                    let detail = try? await client.threadDetail(id: threadID)
                    if Task.isCancelled { return }
                    if let detail {
                        self.activeThread = detail
                        self.phase = ComputerTurnStatus.visiblePhase(detail.phase)
                        if let tid = detail.turn_id {
                            if let old = expectedTurn, old != tid {
                                self.streamingText = ""
                                self.streamingThinking = ""
                                self.activity = []
                                self.activitySeq = 0
                            }
                            expectedTurn = tid
                        }
                        if ComputerTurnStatus.isActive(detail.status), !sawTerminal {
                            attempt += 1
                            if attempt > ComputerStreamRule.maxReconnectAttempts {
                                self.reconnecting = false
                                self.online = false
                                self.error = ComputerHostError.unreachable(
                                    ComputerHostReachability.lostHint
                                ).localizedDescription
                                return
                            }
                            self.reconnecting = true
                            let delay = ComputerStreamRule.backoffSeconds(attempt: attempt)
                            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                            continue
                        }
                    } else if !sawTerminal {
                        attempt += 1
                        if attempt > ComputerStreamRule.maxReconnectAttempts {
                            self.reconnecting = false
                            self.online = false
                            self.error = ComputerHostError.unreachable(
                                ComputerHostReachability.lostHint
                            ).localizedDescription
                            return
                        }
                        self.reconnecting = true
                        let delay = ComputerStreamRule.backoffSeconds(attempt: attempt)
                        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                        continue
                    }
                    self.finishActiveStream(threadID: threadID)
                    await self.refreshCollections()
                    return
                } catch {
                    if Task.isCancelled { return }
                    if ComputerStreamRule.shouldStopRetrying(error) {
                        self.reconnecting = false
                        self.online = false
                        self.error = error.localizedDescription
                        return
                    }
                    attempt += 1
                    if attempt > ComputerStreamRule.maxReconnectAttempts {
                        self.reconnecting = false
                        self.online = false
                        self.error = error.localizedDescription
                        return
                    }
                    self.reconnecting = true
                    let delay = ComputerStreamRule.backoffSeconds(attempt: attempt)
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    continue
                }
            }
        }
        #endif
    }

    private func finishActiveStream(threadID: String) {
        guard activeThread?.id == threadID else { return }
        streaming = false
        streamingText = ""
        streamingThinking = ""
        phase = nil
        reconnecting = false
        pendingPrompt = nil
    }

    /// Applies one SSE frame and returns true when it is the terminal frame of
    /// the turn (so the stream should not be resumed after the server closes).
    private func handleFrame(_ frame: ComputerSSEFrame, threadID: String) -> Bool {
        guard activeThread?.id == threadID,
              let data = frame.data.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return false
        }
        switch frame.event {
        case "text":
            if let chunk = obj["text"] as? String {
                streamingText += chunk
            }
        case "thinking":
            if let chunk = obj["text"] as? String {
                streamingThinking += chunk
            }
        case "phase":
            if let next = obj["phase"] as? String {
                phase = ComputerTurnStatus.visiblePhase(next)
            }
        case "tool_start":
            if let name = obj["name"] as? String {
                activitySeq += 1
                let summary = obj["summary"] as? String ?? name
                activity = ComputerActivity.started(
                    activity,
                    id: "a\(activitySeq)",
                    name: name,
                    summary: summary
                )
            }
        case "tool_result":
            if let name = obj["name"] as? String {
                activitySeq += 1
                activity = ComputerActivity.finished(
                    activity,
                    id: "late-\(activitySeq)",
                    name: name,
                    summary: obj["summary"] as? String,
                    durationMS: (obj["duration_ms"] as? NSNumber)?.intValue,
                    failed: obj["is_error"] as? Bool ?? false,
                    result: obj["result"] as? String
                )
                if name == "todo_write" {
                    Task { [weak self] in
                        guard let self, let detail = try? await self.client?.threadDetail(id: threadID),
                              self.activeThread?.id == threadID else { return }
                        self.activeThread = detail
                    }
                }
            }
        case "plan":
            Task { [weak self] in
                guard let self, let detail = try? await self.client?.threadDetail(id: threadID),
                      self.activeThread?.id == threadID else { return }
                self.activeThread = detail
            }
        case "approval_request", "approval_resolved", "staged_edit":
            Task { [weak self] in
                guard let self else { return }
                if let detail = try? await self.client?.threadDetail(id: threadID),
                   self.activeThread?.id == threadID {
                    self.activeThread = detail
                    self.phase = ComputerTurnStatus.visiblePhase(detail.phase)
                }
                await self.refreshCollections()
            }
        case "status":
            if let status = obj["status"] as? String {
                if let next = obj["phase"] as? String {
                    phase = ComputerTurnStatus.visiblePhase(next)
                }
                if status == "error", let msg = obj["error"] as? String, !msg.isEmpty {
                    error = msg
                }
                if ComputerTurnStatus.isTerminal(status) {
                    phase = nil
                    return true
                }
                // A finished turn keeps its rows; only a new turn clears them.
            }
        default:
            break
        }
        return false
    }
}