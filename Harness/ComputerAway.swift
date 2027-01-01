import Foundation

/// The sessions as they were when the person left the app, kept small enough
/// to save: no titles and no content.
public struct ComputerAwaySnapshot: Codable, Equatable, Sendable {
    public struct Session: Codable, Equatable, Sendable {
        public let active: Bool
        public let failed: Bool
        /// Approvals and edits that were already waiting.
        public let waiting: Int
    }

    public let takenAt: UInt64
    public let sessions: [String: Session]

    public init(threads: [ComputerThreadSummary], now: UInt64) {
        takenAt = now
        sessions = Dictionary(
            threads.map { thread in
                (thread.id, Session(
                    active: ComputerTurnStatus.isActive(thread.status),
                    failed: ComputerAway.failed(thread),
                    waiting: ComputerAway.waiting(thread)
                ))
            },
            uniquingKeysWith: { first, _ in first }
        )
    }
}

/// What changed on the computer while the app was closed: one line, and the
/// session it is most worth opening.
public struct ComputerAwayDigest: Equatable, Sendable {
    public let line: String
    public let threadID: String
}

public enum ComputerAway {
    /// Names shown before the rest become a count.
    static let named = 2

    static func waiting(_ thread: ComputerThreadSummary) -> Int {
        thread.pending_approvals + (thread.pending_edits ?? 0)
    }

    static func failed(_ thread: ComputerThreadSummary) -> Bool {
        ["error", "failed"].contains(thread.status.lowercased())
    }

    /// "api-migration needs you · docs-pass finished". What needs a decision
    /// comes first, then what failed. `nil` when there is nothing to tell.
    /// A chat that was used only at the computer is not news, so it is left out.
    public static func digest(
        since snapshot: ComputerAwaySnapshot,
        threads: [ComputerThreadSummary],
        word: (String) -> String = { $0 }
    ) -> ComputerAwayDigest? {
        var news: [(rank: Int, thread: ComputerThreadSummary, word: String)] = []
        for thread in threads {
            let before = snapshot.sessions[thread.id]
            let isNew = before == nil && thread.updated_at >= snapshot.takenAt
            guard before != nil || isNew else { continue }
            if waiting(thread) > (before?.waiting ?? 0) {
                news.append((0, thread, "needs you"))
            } else if failed(thread), before?.failed != true {
                news.append((1, thread, "failed"))
            } else if before?.active == true, !failed(thread), !ComputerTurnStatus.isActive(thread.status) {
                news.append((2, thread, "finished"))
            }
        }
        news.sort { lhs, rhs in
            lhs.rank != rhs.rank ? lhs.rank < rhs.rank : lhs.thread.updated_at > rhs.thread.updated_at
        }
        guard let first = news.first else { return nil }
        var parts = news.prefix(named).map { "\(name($0.thread)) \(word($0.word))" }
        if news.count > named { parts.append("\(news.count - named) \(word("more"))") }
        return ComputerAwayDigest(line: parts.joined(separator: " · "), threadID: first.thread.id)
    }

    private static func name(_ thread: ComputerThreadSummary) -> String {
        let title = thread.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? ComputerSessions.presetName(thread.app_preset) : title
    }
}
