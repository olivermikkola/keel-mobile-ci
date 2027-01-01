import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ComputerHostTests: XCTestCase {
    private let validFingerprint = String(repeating: "a", count: 64)
    private let validToken = "token_0123456789abcdef"

    func testParsesValidPairingURIWithLANAndTailscale() throws {
        let uri = "keelpair://v1?n=Oliver%20Beelink&u=https%3A%2F%2F192.168.1.42%3A11488%2Chttps%3A%2F%2F100.88.12.5%3A11488&f=\(validFingerprint)&t=\(validToken)"
        let bundle = try ComputerPairingBundle.parse(uri)
        XCTAssertEqual(bundle.version, 1)
        XCTAssertEqual(bundle.hostName, "Oliver Beelink")
        XCTAssertEqual(bundle.urls, ["https://192.168.1.42:11488", "https://100.88.12.5:11488"])
        XCTAssertEqual(bundle.fingerprint, validFingerprint)
        XCTAssertEqual(bundle.token, validToken)
    }

    func testRejectsHTTPAndMalformedPairingLinks() {
        let httpURI = "keelpair://v1?n=PC&u=http%3A%2F%2F192.168.1.42%3A11488&f=\(validFingerprint)&t=\(validToken)"
        XCTAssertThrowsError(try ComputerPairingBundle.parse(httpURI))

        let shortFP = "keelpair://v1?n=PC&u=https%3A%2F%2F192.168.1.42%3A11488&f=deadbeef&t=\(validToken)"
        XCTAssertThrowsError(try ComputerPairingBundle.parse(shortFP))

        let badScheme = "https://example.com?n=PC&u=https%3A%2F%2F127.0.0.1%3A11488&f=\(validFingerprint)&t=\(validToken)"
        XCTAssertThrowsError(try ComputerPairingBundle.parse(badScheme))

        let embeddedCreds = "keelpair://v1?n=PC&u=https%3A%2F%2Fuser%3Apass%40192.168.1.42%3A11488&f=\(validFingerprint)&t=\(validToken)"
        XCTAssertThrowsError(try ComputerPairingBundle.parse(embeddedCreds))

        let shortToken = "keelpair://v1?n=PC&u=https%3A%2F%2F192.168.1.42%3A11488&f=\(validFingerprint)&t=short"
        XCTAssertThrowsError(try ComputerPairingBundle.parse(shortToken))
    }

    func testSavedComputerProfileOrdersPreferredURLFirst() {
        let profile = SavedComputerProfile(
            hostName: "Beelink",
            urls: ["https://192.168.1.42:11488", "https://100.88.12.5:11488"],
            preferredURL: "https://100.88.12.5:11488"
        )
        XCTAssertEqual(profile.orderedURLs, ["https://100.88.12.5:11488", "https://192.168.1.42:11488"])
    }

    func testSSEParserHandlesReplayAndKeepaliveComments() {
        var parser = ComputerSSEParser()
        XCTAssertNil(parser.feed(line: ": ping"))
        XCTAssertNil(parser.feed(line: "id: 7"))
        XCTAssertNil(parser.feed(line: "event: text"))
        XCTAssertNil(parser.feed(line: #"data: {"text":"Hello "}"#))
        let frame1 = parser.feed(line: "")
        XCTAssertEqual(frame1, ComputerSSEFrame(seq: 7, event: "text", data: #"{"text":"Hello "}"#))

        XCTAssertNil(parser.feed(line: "id: 8"))
        XCTAssertNil(parser.feed(line: "event: approval_request"))
        XCTAssertNil(parser.feed(line: #"data: {"id":"a1","tool":"run_shell","summary":"cargo test","arguments_json":"{}"}"#))
        let frame2 = parser.feed(line: "")
        XCTAssertEqual(frame2?.seq, 8)
        XCTAssertEqual(frame2?.event, "approval_request")
    }

    func testDecodesHostInfoAndThreadDetailPayloads() throws {
        let infoJSON = """
        {
          "protocol_version": 1,
          "host_name": "Beelink",
          "desktop_version": "0.7.2",
          "model_name": "Inkling 2 Mini",
          "model_id": "inkling-2-mini",
          "runtime_state": "running",
          "available_models": [{"id": "inkling-2-mini", "name": "Inkling 2 Mini", "installed": true}],
          "active_turns": 1,
          "pending_approvals": 0,
          "schedule_count": 2
        }
        """.data(using: .utf8)!
        let info = try JSONDecoder().decode(ComputerHostInfo.self, from: infoJSON)
        XCTAssertEqual(info.host_name, "Beelink")
        XCTAssertEqual(info.model_name, "Inkling 2 Mini")
        XCTAssertEqual(info.schedule_count, 2)
        // A computer that doesn't list its features is offered neither.
        XCTAssertFalse(info.canUndoEdits)
        XCTAssertFalse(info.canApplySeveralEdits)
        let newer = String(decoding: infoJSON, as: UTF8.self).replacingOccurrences(
            of: "\"schedule_count\": 2", with: "\"schedule_count\": 2, \"features\": [\"undo_edit\", \"apply_edits\", \"later\"]"
        )
        let newerInfo = try JSONDecoder().decode(ComputerHostInfo.self, from: Data(newer.utf8))
        XCTAssertTrue(newerInfo.canUndoEdits)
        XCTAssertTrue(newerInfo.canApplySeveralEdits)

        let schedJSON = """
        {
          "id": "s1",
          "name": "Morning brief",
          "prompt": "Summarize today's notes",
          "app_preset": "chat",
          "workspace_path": null,
          "interval_minutes": 1440,
          "repeat": true,
          "enabled": true,
          "watch_path": "/home/user/notes",
          "last_run_at": null,
          "next_run_at": 1800000000,
          "last_thread_id": null,
          "last_status": "idle"
        }
        """.data(using: .utf8)!
        let sched = try JSONDecoder().decode(ComputerSchedule.self, from: schedJSON)
        XCTAssertEqual(sched.name, "Morning brief")
        XCTAssertTrue(sched.repeat_enabled)
        XCTAssertEqual(sched.watch_path, "/home/user/notes")
    }

    func testDecodesFolderList() throws {
        let json = """
        {"folders": [
          {"name": "keel-desktop", "path": "/home/me/Projects/keel-desktop"},
          {"name": "Keel", "path": "/home/me/Keel"}
        ]}
        """.data(using: .utf8)!
        struct Envelope: Decodable { let folders: [ComputerFolder] }
        let folders = try JSONDecoder().decode(Envelope.self, from: json).folders
        XCTAssertEqual(folders.map(\.name), ["keel-desktop", "Keel"])
        XCTAssertEqual(folders[0].id, "/home/me/Projects/keel-desktop")
    }

    func testFolderDisplayNameHandlesUnixAndWindowsPaths() {
        XCTAssertEqual(ComputerFolderChoice.displayName("/home/me/Projects/keel-desktop"), "keel-desktop")
        XCTAssertEqual(ComputerFolderChoice.displayName("/home/me/Keel/"), "Keel")
        XCTAssertEqual(ComputerFolderChoice.displayName("C:\\Users\\me\\Projects\\app"), "app")
        XCTAssertEqual(ComputerFolderChoice.displayName("/"), "/")
    }

    func testCurrentFolderForOpenThreadAndForNextNewChat() {
        let folders = [
            ComputerFolder(name: "keel-desktop", path: "/p/keel-desktop"),
            ComputerFolder(name: "Keel", path: "/home/me/Keel"),
        ]
        // An open thread shows its own folder; Chat threads show none.
        XCTAssertEqual(
            ComputerFolderChoice.current(threadPreset: "general", threadFolder: "/p/gta", newChatPreset: "chat", picked: nil, folders: folders),
            "/p/gta"
        )
        XCTAssertNil(
            ComputerFolderChoice.current(threadPreset: "chat", threadFolder: nil, newChatPreset: "general", picked: nil, folders: folders)
        )
        // Next new chat: the computer's default, or the phone's pick if still offered.
        XCTAssertEqual(
            ComputerFolderChoice.current(threadPreset: nil, threadFolder: nil, newChatPreset: "code", picked: nil, folders: folders),
            "/p/keel-desktop"
        )
        XCTAssertEqual(
            ComputerFolderChoice.current(threadPreset: nil, threadFolder: nil, newChatPreset: "code", picked: "/home/me/Keel", folders: folders),
            "/home/me/Keel"
        )
        XCTAssertEqual(
            ComputerFolderChoice.current(threadPreset: nil, threadFolder: nil, newChatPreset: "code", picked: "/gone", folders: folders),
            "/p/keel-desktop"
        )
        // New Chat-mode chats and older computers (no folder list) show nothing.
        XCTAssertNil(
            ComputerFolderChoice.current(threadPreset: nil, threadFolder: nil, newChatPreset: "chat", picked: nil, folders: folders)
        )
        XCTAssertNil(
            ComputerFolderChoice.current(threadPreset: nil, threadFolder: nil, newChatPreset: "general", picked: nil, folders: [])
        )
    }

    func testUnreachableExplainsFirewallWhenEveryAddressTimesOut() {
        // What happened on 2026-12-10: Keel Desktop listened on 11488 but ufw dropped
        // the phone's packets, so both the LAN and Tailscale addresses timed out.
        let text = ComputerHostReachability.explain(failures: [.timedOut, .timedOut], fallback: "The request timed out.")
        XCTAssertEqual(text, ComputerHostReachability.firewallHint)
        XCTAssertTrue(text.contains("Allow phones to connect"))
        XCTAssertEqual(ComputerHostError.unreachable(text).errorDescription, text)
    }

    func testUnreachableExplainsRefusedConnection() {
        XCTAssertEqual(
            ComputerHostReachability.explain(failures: [.cannotConnectToHost, .timedOut], fallback: nil),
            ComputerHostReachability.refusedHint
        )
    }

    func testUnreachableExplainsOfflinePhoneFirst() {
        XCTAssertEqual(
            ComputerHostReachability.explain(failures: [.timedOut, .notConnectedToInternet], fallback: nil),
            ComputerHostReachability.offlineHint
        )
    }

    func testUnreachableExplainsPinnedCertificateMismatch() {
        XCTAssertEqual(
            ComputerHostReachability.explain(failures: [.cancelled], fallback: nil),
            ComputerHostReachability.certificateHint
        )
    }

    func testUnreachableFallsBackToSystemMessage() {
        let text = ComputerHostReachability.explain(failures: [.cannotFindHost], fallback: "A server with the specified hostname could not be found.")
        XCTAssertTrue(text.contains("could not be found"))
        XCTAssertFalse(text.contains("Wi-Fi or Tailscale"))
    }
}
