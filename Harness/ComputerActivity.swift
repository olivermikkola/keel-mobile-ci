import Foundation

/// One tool call the computer made, as a phone row. The host sends a start and
/// a result frame; this is the pair collapsed into a line that can say what
/// ran, whether it worked and how long it took.
public struct ComputerActivityRow: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    /// "read_file src/charge.rs" — the host's human summary of the call.
    public let summary: String
    public let durationMS: Int?
    public let failed: Bool
    public let running: Bool
    /// What the tool returned, ready to show. `nil` while it runs, and from a
    /// computer that didn't send it.
    public let result: String?

    public init(
        id: String,
        name: String,
        summary: String,
        durationMS: Int? = nil,
        failed: Bool = false,
        running: Bool = false,
        result: String? = nil
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.durationMS = durationMS
        self.failed = failed
        self.running = running
        self.result = ComputerActivity.shown(result)
    }
}

public enum ComputerActivity {
    /// Older rows are dropped once the log passes this; a long turn should not
    /// grow the phone's memory for a list nobody scrolls to the top of.
    public static let limit = 50
    /// Rows shown in the strip before the user expands it.
    public static let collapsedRows = 3
    /// A longer result is cut, and says so: fifty rows are kept in memory.
    static let resultCharacters = 20_000

    static func shown(_ result: String?) -> String? {
        guard let result, !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard result.count > resultCharacters else { return result }
        return result.prefix(resultCharacters) + "\n\n… The rest is on the computer."
    }

    /// "Finished in 1.4s", "Failed", "Running".
    public static func outcome(_ row: ComputerActivityRow) -> String {
        if row.running { return "Running" }
        let word = row.failed ? "Failed" : "Finished"
        return durationText(row.durationMS).map { "\(word) in \($0)" } ?? word
    }

    /// The steps of a session's latest reply, from its saved messages: a session
    /// opened after the work was done has no events left to replay.
    public static func saved(_ messages: [ComputerMessage]) -> [ComputerActivityRow] {
        guard let last = messages.last, last.role == "assistant" else { return [] }
        let calls = last.tool_calls ?? []
        return calls.enumerated().suffix(limit).map { index, call in
            ComputerActivityRow(
                id: "saved-\(last.id)-\(index)",
                name: call.name,
                summary: summary(call),
                failed: call.is_error,
                result: call.result
            )
        }
    }

    private static func summary(_ call: ComputerToolLog) -> String {
        let strings = call.arguments?.strings ?? [:]
        guard let detail = ["command", "path", "pattern", "query", "sql", "url"].lazy
            .compactMap({ strings[$0] }).first else { return call.name }
        let line = detail.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return "\(call.name) \(line.count > 64 ? line.prefix(61) + "…" : line)"
    }

    public static func started(
        _ rows: [ComputerActivityRow],
        id: String,
        name: String,
        summary: String
    ) -> [ComputerActivityRow] {
        var next = rows
        next.append(ComputerActivityRow(id: id, name: name, summary: summary, running: true))
        if next.count > limit { next.removeFirst(next.count - limit) }
        return next
    }

    /// Closes the newest running row with the same tool name. A result with no
    /// matching start (a replayed stream, a reconnect) is added as a finished
    /// row rather than dropped: the work did happen.
    public static func finished(
        _ rows: [ComputerActivityRow],
        id: String? = nil,
        name: String,
        summary: String?,
        durationMS: Int?,
        failed: Bool,
        result: String? = nil
    ) -> [ComputerActivityRow] {
        guard let index = rows.lastIndex(where: { $0.running && $0.name == name }) else {
            var next = rows
            next.append(
                ComputerActivityRow(
                    id: id ?? "late-\(UUID().uuidString)",
                    name: name,
                    summary: summary ?? name,
                    durationMS: durationMS,
                    failed: failed,
                    running: false,
                    result: result
                )
            )
            if next.count > limit { next.removeFirst(next.count - limit) }
            return next
        }
        var next = rows
        let open = next[index]
        next[index] = ComputerActivityRow(
            id: open.id,
            name: open.name,
            summary: summary ?? open.summary,
            durationMS: durationMS,
            failed: failed,
            running: false,
            result: result
        )
        return next
    }

    /// The rows the strip shows while collapsed: the newest ones, oldest first.
    public static func collapsed(_ rows: [ComputerActivityRow]) -> ArraySlice<ComputerActivityRow> {
        rows.suffix(collapsedRows)
    }

    /// "7 steps", "7 steps · 1 running", "7 steps · 1 failed".
    public static func summaryLine(_ rows: [ComputerActivityRow]) -> String? {
        guard !rows.isEmpty else { return nil }
        let steps = "\(rows.count) step\(rows.count == 1 ? "" : "s")"
        if rows.contains(where: \.running) { return "\(steps) · running" }
        if rows.contains(where: \.failed) { return "\(steps) · something failed" }
        return steps
    }

    /// "84ms", "1.4s", "12s". Sub-second reads in milliseconds because that is
    /// the scale of a local file read.
    public static func durationText(_ ms: Int?) -> String? {
        guard let ms, ms >= 0 else { return nil }
        if ms < 1_000 { return "\(ms)ms" }
        if ms < 10_000 { return String(format: "%.1fs", Double(ms) / 1_000) }
        return "\(ms / 1_000)s"
    }
}
