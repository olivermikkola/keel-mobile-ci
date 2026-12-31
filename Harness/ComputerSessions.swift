import Foundation

/// One row of the sidebar's machine section: a computer thread reduced to what
/// a phone row can carry — a title, a state, where it works, and how old it is.
///
/// Formatting and ordering live here (plain Foundation) so they are unit-tested
/// on Linux with `swift test`; the SwiftUI row only renders what this returns.
public struct ComputerSessionRow: Equatable, Identifiable, Sendable {
    /// Rank order doubles as sidebar order: what needs a human first, then what
    /// broke, then what is working, then everything else.
    public enum State: Int, Equatable, Sendable {
        case needsYou = 0
        case failed = 1
        case running = 2
        case idle = 3
    }

    public let id: String
    public let title: String
    public let state: State
    /// Short word for the trailing pill. `nil` for a quiet, idle session so the
    /// list is not a wall of labels.
    public let statusWord: String?
    /// "Work · api" or "12 messages": the one line under the title.
    public let fact: String
    /// "now", "4m", "3h", "2d", "3w".
    public let age: String
    public let pendingApprovals: Int
    /// Files staged for review; also a decision waiting on a human.
    public let pendingEdits: Int
    public let updatedAt: UInt64

    public var needsYou: Bool { state == .needsYou }
}

public enum ComputerSessions {
    /// Rows shown before "See all". Three fits under a phone's session list
    /// without pushing recents off screen.
    public static let sidebarLimit = 3

    /// Sidebar order: needs you → failed → running → idle, newest first inside
    /// each group, title as the tiebreak so the order never flickers between
    /// refreshes.
    public static func rows(from threads: [ComputerThreadSummary], now: UInt64) -> [ComputerSessionRow] {
        threads.map { row($0, now: now) }.sorted { lhs, rhs in
            if lhs.state != rhs.state { return lhs.state.rawValue < rhs.state.rawValue }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    public static func row(_ thread: ComputerThreadSummary, now: UInt64) -> ComputerSessionRow {
        let state: ComputerSessionRow.State
        let word: String?
        switch thread.status.lowercased() {
        case "error", "failed":
            state = .failed
            word = "Failed"
        case "running":
            state = .running
            word = "Running"
        case "waiting_approval":
            state = .needsYou
            word = "Needs you"
        case "done", "finished", "complete":
            state = .idle
            word = "Done"
        default:
            state = .idle
            word = nil
        }
        // A staged decision outranks the status string: the turn can be parked
        // with status "idle" while an approval or an edit is still pending.
        let pendingEdits = thread.pending_edits ?? 0
        let needsYou = thread.pending_approvals > 0 || pendingEdits > 0
        let needsYouWord = thread.pending_approvals > 0
            ? "Needs you"
            : plainCount(pendingEdits, "edit") + " to review"
        return ComputerSessionRow(
            id: thread.id,
            title: thread.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? presetName(thread.app_preset)
                : thread.title,
            state: needsYou ? .needsYou : state,
            statusWord: needsYou ? needsYouWord : word,
            fact: fact(thread),
            age: age(updatedAt: thread.updated_at, now: now),
            pendingApprovals: thread.pending_approvals,
            pendingEdits: pendingEdits,
            updatedAt: thread.updated_at
        )
    }

    /// "Online · 2 sessions", "Online · 1 waiting", "Asleep · 12m", "Offline".
    /// Never claims a computer is asleep when we simply have not heard from it.
    public static func stateLine(
        online: Bool,
        lastSeen: UInt64?,
        now: UInt64,
        sessions: Int,
        waiting: Int
    ) -> String {
        if online {
            if waiting > 0 { return "Online · \(waiting) waiting" }
            if sessions == 0 { return "Online · no sessions" }
            return "Online · \(sessions) session\(sessions == 1 ? "" : "s")"
        }
        guard let lastSeen else { return "Offline" }
        return "Asleep · \(age(updatedAt: lastSeen, now: now))"
    }

    public static func age(updatedAt: UInt64, now: UInt64) -> String {
        guard updatedAt > 0, now > updatedAt else { return "now" }
        let seconds = now - updatedAt
        if seconds < 60 { return "now" }
        if seconds < 3_600 { return "\(seconds / 60)m" }
        if seconds < 86_400 { return "\(seconds / 3_600)h" }
        if seconds < 604_800 { return "\(seconds / 86_400)d" }
        return "\(seconds / 604_800)w"
    }

    /// The line under the title: where the session works, else how much it holds.
    static func fact(_ thread: ComputerThreadSummary) -> String {
        let preset = presetName(thread.app_preset)
        if let path = thread.workspace_path, !path.isEmpty {
            let folder = URL(fileURLWithPath: path).lastPathComponent
            if !folder.isEmpty, folder != "/" {
                // The branch is what tells two sessions in one folder apart.
                if let branch = thread.branch, !branch.isEmpty {
                    return "\(preset) · \(folder) · \(branch)"
                }
                return "\(preset) · \(folder)"
            }
        }
        if thread.message_count > 0 {
            let count = thread.message_count
            return "\(preset) · \(count) message\(count == 1 ? "" : "s")"
        }
        return preset
    }

    /// "1 edit", "3 edits" — the word the row uses for staged files.
    static func plainCount(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }

    static func presetName(_ preset: String) -> String {
        switch preset.lowercased() {
        case "chat": return "Chat"
        case "general", "work": return "Work"
        case "code": return "Code"
        default:
            let trimmed = preset.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let first = trimmed.first else { return "Session" }
            return String(first).uppercased() + trimmed.dropFirst()
        }
    }
}
