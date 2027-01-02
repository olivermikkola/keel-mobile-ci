import Foundation

/// Decides when to ask for an App Store rating: only someone who has got
/// several finished replies on more than one day, at most once per app version
/// and never twice within four months. iOS has the last word on whether the
/// system sheet appears (at most three times a year).
public struct ReviewPrompt: Codable, Equatable, Sendable {
    public static let repliesNeeded = 6
    public static let daysNeeded = 2
    public static let quietPeriod: TimeInterval = 120 * 86_400

    public private(set) var replies = 0
    public private(set) var days = 0
    public private(set) var lastDay: String?
    public private(set) var askedVersion: String?
    public private(set) var askedAt: Date?

    public init() {}

    /// Counts one finished reply.
    public mutating func recordReply(at now: Date, calendar: Calendar = .current) {
        replies = min(replies + 1, 1_000)
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        let day = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
        if day != lastDay {
            lastDay = day
            days = min(days + 1, 1_000)
        }
    }

    public func shouldAsk(version: String, at now: Date) -> Bool {
        guard replies >= Self.repliesNeeded, days >= Self.daysNeeded, askedVersion != version else { return false }
        guard let askedAt else { return true }
        return now.timeIntervalSince(askedAt) >= Self.quietPeriod
    }

    /// Remembers the ask and starts counting again for the next version.
    public mutating func recordAsk(version: String, at now: Date) {
        askedVersion = version
        askedAt = now
        replies = 0
        days = 0
        lastDay = nil
    }
}
