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

    private var client: ComputerHostClient?
    private var streamTask: Task<Void, Never>?
    private var lastSeq: UInt64 = 0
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
        restoreSavedPairing()
    }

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
        activity = []
        activitySeq = 0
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
        streamTask?.cancel()
        streamTask = nil
        error = nil
        streamingText = ""
        streamingThinking = ""
        activity = []
        activitySeq = 0
        do {
            let detail = try await client.threadDetail(id: id)
            activeThread = detail
            lastSeq = detail.latest_seq
            if detail.status == "running" || detail.status == "waiting_approval" {
                attachEventStream(threadID: detail.id, afterSeq: 0)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func send(prompt: String, preset: String = "chat", enableThinking: Bool = false) async {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let client else {
            error = ComputerHostError.notPaired.localizedDescription
            return
        }
        error = nil
        var thread = activeThread
        if thread == nil {
            thread = await createThread(preset: preset)
        }
        guard let target = thread else { return }
        streamingText = ""
        streamingThinking = ""
        activity = []
        activitySeq = 0
        do {
            let reply = try await client.sendMessage(threadID: target.id, prompt: trimmed, enableThinking: enableThinking)
            if let refreshed = try? await client.threadDetail(id: target.id) {
                activeThread = refreshed
            }
            attachEventStream(threadID: target.id, afterSeq: reply.after_seq)
            await refreshCollections()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func stopActiveTurn() async {
        guard let client, let id = activeThread?.id else { return }
        streamTask?.cancel()
        streamTask = nil
        do {
            try await client.cancelThread(id: id)
            if let detail = try? await client.threadDetail(id: id) {
                activeThread = detail
            }
            streamingText = ""
            streamingThinking = ""
            activity = []
            activitySeq = 0
            await refreshCollections()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func respondApproval(_ approval: ComputerApproval, decision: String) async {
        guard let client, let id = activeThread?.id else { return }
        do {
            try await client.respondApproval(threadID: id, approvalID: approval.id, decision: decision)
            if let detail = try? await client.threadDetail(id: id) {
                activeThread = detail
            }
            await refreshCollections()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func resolveEdit(_ edit: ComputerStagedEdit, action: String) async {
        guard let client, let id = activeThread?.id else { return }
        do {
            try await client.resolveEdit(threadID: id, editID: edit.id, action: action)
            if let detail = try? await client.threadDetail(id: id) {
                activeThread = detail
            }
        } catch {
            self.error = error.localizedDescription
        }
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

    private func attachEventStream(threadID: String, afterSeq: UInt64) {
        #if !os(Linux)
        guard let client else { return }
        streamTask?.cancel()
        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await frame in client.streamEvents(threadID: threadID, afterSeq: afterSeq) {
                    if Task.isCancelled { break }
                    self.lastSeq = max(self.lastSeq, frame.seq)
                    self.handleFrame(frame, threadID: threadID)
                }
            } catch {
                if !Task.isCancelled {
                    self.error = error.localizedDescription
                }
            }
            if !Task.isCancelled, self.activeThread?.id == threadID {
                if let detail = try? await client.threadDetail(id: threadID) {
                    self.activeThread = detail
                }
                self.streamingText = ""
                self.streamingThinking = ""
                await self.refreshCollections()
            }
        }
        #endif
    }

    private func handleFrame(_ frame: ComputerSSEFrame, threadID: String) {
        guard activeThread?.id == threadID,
              let data = frame.data.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return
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
                activity = ComputerActivity.finished(
                    activity,
                    name: name,
                    summary: obj["summary"] as? String,
                    durationMS: (obj["duration_ms"] as? NSNumber)?.intValue,
                    failed: obj["is_error"] as? Bool ?? false
                )
            }
        case "approval_request", "approval_resolved", "staged_edit":
            Task {
                if let detail = try? await client?.threadDetail(id: threadID) {
                    self.activeThread = detail
                }
                await self.refreshCollections()
            }
        case "status":
            if let status = obj["status"] as? String {
                if status == "error", let msg = obj["error"] as? String, !msg.isEmpty {
                    error = msg
                }
                // A finished turn keeps its rows; only a new turn clears them.
            }
        default:
            break
        }
    }
}