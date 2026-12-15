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
    }

    static let argument = "--computer-decisions-fixture"

    static func seed() -> Seed? {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return nil }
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
            schedule_count: 0
        )
        let summary = ComputerThreadSummary(
            id: "fx-decisions", title: "api-migration", app_preset: "code",
            workspace_path: "/Users/oliver/src/api", status: "waiting_approval",
            pending_approvals: 1, message_count: 2, updated_at: now - 120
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
                             arguments_json: "{}"),
        ]
        let edits = [
            ComputerStagedEdit(id: "ed1", kind: "modify", path: "src/charge.rs", new_path: nil,
                               summary: "Thread the idempotency key through charge()",
                               diff: "@@ -118,7 +118,9 @@", added_lines: 42, removed_lines: 11,
                               status: "pending"),
        ]
        let detail = ComputerThreadDetail(
            id: summary.id, title: summary.title, app_preset: summary.app_preset,
            workspace_path: summary.workspace_path, status: summary.status,
            messages: messages, staged_edits: edits, pending_approvals: approvals,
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
                                    durationMS: 84, failed: false, running: false),
                ComputerActivityRow(id: "a2", name: "propose_edit", summary: "propose_edit src/charge.rs",
                                    durationMS: 1_400, failed: false, running: false),
                ComputerActivityRow(id: "a3", name: "run_shell", summary: "run_shell cargo test charge::retry",
                                    running: true),
            ]
        )
    }
}
#endif
