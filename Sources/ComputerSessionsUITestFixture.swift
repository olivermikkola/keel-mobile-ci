#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Recorded session list for the menu's machine section. No network, no
/// Keychain and no model: it exists only so a UI test can check how rows are
/// ordered and labelled after pairing, without a real computer.
enum ComputerSessionsUITestFixture {
    struct Seed {
        let profile: SavedComputerProfile
        let info: ComputerHostInfo
        let threads: [ComputerThreadSummary]
        let lastSeen: UInt64
    }

    static let argument = "--computer-sessions-fixture"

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
        let threads = [
            ComputerThreadSummary(id: "fx-idle-old", title: "Interactive Physics Simulation",
                                  app_preset: "chat", workspace_path: nil, status: "idle",
                                  pending_approvals: 0, message_count: 12, updated_at: now - 3 * 86_400),
            ComputerThreadSummary(id: "fx-running", title: "docs-pass", app_preset: "code",
                                  workspace_path: "/Users/oliver/src/keel", status: "running",
                                  pending_approvals: 0, message_count: 6, updated_at: now - 120),
            ComputerThreadSummary(id: "fx-needs", title: "api-migration", app_preset: "code",
                                  workspace_path: "/Users/oliver/src/api", status: "waiting_approval",
                                  pending_approvals: 1, message_count: 9, updated_at: now - 240,
                                  branch: "feat/retry", pending_edits: 2),
            ComputerThreadSummary(id: "fx-idle-recent", title: "3D Tools for iPhone", app_preset: "general",
                                  workspace_path: "/Users/oliver/src/tools", status: "idle",
                                  pending_approvals: 0, message_count: 3, updated_at: now - 600),
        ]
        return Seed(
            profile: SavedComputerProfile(
                hostName: "Studio",
                urls: ["https://127.0.0.1:11488"],
                preferredURL: "https://127.0.0.1:11488"
            ),
            info: info,
            threads: threads,
            lastSeen: now
        )
    }
}
#endif
