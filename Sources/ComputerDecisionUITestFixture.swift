#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Recorded session with two decisions waiting (one approval, one staged edit).
/// No network, no Keychain, no model: it exists so a UI test can check that
/// decisions are pinned above the composer instead of sitting in the transcript.
enum ComputerDecisionUITestFixture {
    struct Seed {
        let profile: SavedComputerProfile
        let info: ComputerHostInfo
        let threads: [ComputerThreadSummary]
        let detail: ComputerThreadDetail
        let activity: [ComputerActivityRow]
        let away: ComputerAwayDigest?
    }

    static let argument = "--computer-decisions-fixture"
    /// The same session after its reply finished, with two files to review.
    static let reviewArgument = "--computer-review-fixture"

    static func seed() -> Seed? {
        let finished = ProcessInfo.processInfo.arguments.contains(reviewArgument)
        guard finished || ProcessInfo.processInfo.arguments.contains(argument) else { return nil }
        let now = UInt64(Date().timeIntervalSince1970)
        let info = ComputerHostInfo(
            protocol_version: 1,
            host_name: "Studio",
            desktop_version: "1.0",
            model_name: "Bonsai 2 9B",
            model_id: "bonsai-2-9b",
            runtime_state: "ready",
            available_models: [],
            active_turns: 1,
            pending_approvals: 1,
            schedule_count: 0,
            // The session that is still working stands in for an older computer.
            features: finished ? ["undo_edit", "apply_edits"] : nil
        )
        let summary = ComputerThreadSummary(
            id: "fx-decisions", title: "api-migration", app_preset: "code",
            workspace_path: "/Users/oliver/src/api", status: finished ? "done" : "waiting_approval",
            pending_approvals: finished ? 0 : 1, message_count: 2, updated_at: now - 120
        )
        let messages = [
            ComputerMessage(id: "m1", role: "user", content: "Make retries idempotent.",
                            thinking: nil, tool_calls: nil, status: nil),
            ComputerMessage(id: "m2", role: "assistant", content: "I threaded the key through the retry loop.",
                            thinking: nil, tool_calls: nil, status: nil),
        ]
        let approvals = [
            ComputerApproval(id: "ap1", tool: "run_shell",
                             summary: "cargo test charge::retry -- --nocapture",
                             arguments_json: #"{"command":"cargo test charge::retry -- --nocapture"}"#),
        ]
        let edits = finished ? reviewEdits : [
            ComputerStagedEdit(id: "ed1", kind: "modify", path: "src/charge.rs", new_path: nil,
                               summary: "Thread the idempotency key through charge()",
                               diff: "@@ -118,7 +118,9 @@", added_lines: 42, removed_lines: 11,
                               status: "pending"),
        ]
        let detail = ComputerThreadDetail(
            id: summary.id, title: summary.title, app_preset: summary.app_preset,
            workspace_path: summary.workspace_path, status: summary.status,
            messages: messages, staged_edits: edits, pending_approvals: finished ? [] : approvals,
            latest_seq: 0, error: nil, updated_at: summary.updated_at,
            plan: [
                ComputerTodoStep(description: "Read the charge path", status: "completed"),
                ComputerTodoStep(description: "Thread the key through retries", status: "in_progress"),
                ComputerTodoStep(description: "Run charge::retry tests", status: "pending"),
            ]
        )
        return Seed(
            profile: SavedComputerProfile(hostName: "Studio",
                                          urls: ["https://127.0.0.1:11488"],
                                          preferredURL: "https://127.0.0.1:11488"),
            info: info,
            threads: [summary],
            detail: detail,
            activity: [
                ComputerActivityRow(id: "a1", name: "read_file", summary: "read_file src/charge.rs",
                                    durationMS: 84, failed: false, running: false,
                                    result: "pub fn charge(order: &Order) -> Receipt {"),
                ComputerActivityRow(id: "a2", name: "propose_edit", summary: "propose_edit src/charge.rs",
                                    durationMS: 1_400, failed: false, running: false),
                ComputerActivityRow(id: "a3", name: "run_shell", summary: "run_shell cargo test charge::retry",
                                    running: true),
            ],
            away: finished ? nil : ComputerAwayDigest(line: "api-migration needs you", threadID: summary.id)
        )
    }

    /// One long file changed at both ends, with the shortened `diff` a computer
    /// sends beside the full text, and one new file.
    private static var reviewEdits: [ComputerStagedEdit] {
        let before = (1...200).map { "line \($0)" }
        var after = before
        after[1] = "line 2, changed near the top"
        after[189] = "line 190, changed near the end"
        return [
            ComputerStagedEdit(
                id: "ed1", kind: "edit", path: "src/charge.rs", new_path: nil,
                summary: "Edit src/charge.rs", diff: "--- a/src/charge.rs\n+++ b/src/charge.rs\n",
                added_lines: 2, removed_lines: 2, status: "pending",
                old_content: before.joined(separator: "\n") + "\n",
                new_content: after.joined(separator: "\n") + "\n"
            ),
            ComputerStagedEdit(
                id: "ed2", kind: "create", path: "src/retry.rs", new_path: nil,
                summary: "Create src/retry.rs", diff: "", added_lines: 1, removed_lines: 0,
                status: "pending", new_content: "pub const RETRIES: u32 = 3;\n"
            ),
        ]
    }

    static func answering(_ id: String, in thread: ComputerThreadDetail) -> ComputerThreadDetail {
        copy(thread, edits: thread.staged_edits, approvals: thread.pending_approvals.filter { $0.id != id })
    }

    /// The session as a computer would return it after a decision.
    static func resolving(_ id: String, action: String, in thread: ComputerThreadDetail) -> ComputerThreadDetail {
        let edits = thread.staged_edits.map { edit in
            guard edit.id == id else { return edit }
            return ComputerStagedEdit(
                id: edit.id, kind: edit.kind, path: edit.path, new_path: edit.new_path,
                summary: edit.summary, diff: edit.diff, added_lines: edit.added_lines,
                removed_lines: edit.removed_lines, status: ["apply": "applied", "undo": "reverted"][action] ?? "discarded",
                old_content: edit.old_content, new_content: edit.new_content
            )
        }
        return copy(thread, edits: edits, approvals: thread.pending_approvals)
    }

    private static func copy(
        _ thread: ComputerThreadDetail, edits: [ComputerStagedEdit], approvals: [ComputerApproval]
    ) -> ComputerThreadDetail {
        ComputerThreadDetail(
            id: thread.id, title: thread.title, app_preset: thread.app_preset,
            workspace_path: thread.workspace_path, status: thread.status,
            messages: thread.messages, staged_edits: edits, pending_approvals: approvals,
            latest_seq: thread.latest_seq, error: thread.error, updated_at: thread.updated_at,
            plan: thread.plan
        )
    }
}
#endif
