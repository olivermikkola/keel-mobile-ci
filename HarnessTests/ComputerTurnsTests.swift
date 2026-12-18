import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ComputerTurnsTests: XCTestCase {
    func testGetRetriesAnyNetworkError() {
        XCTAssertTrue(ComputerRequestPolicy.mayTryNextBase(
            method: "GET", idempotent: false, errorCode: .timedOut))
        XCTAssertTrue(ComputerRequestPolicy.mayTryNextBase(
            method: "GET", idempotent: false, errorCode: .networkConnectionLost))
    }

    func testNonIdempotentPostOnlyRetriesWhenTheRequestNeverReachedTheHost() {
        // Connection refused / offline / TLS failure happen before HTTP is sent.
        XCTAssertTrue(ComputerRequestPolicy.mayTryNextBase(
            method: "POST", idempotent: false, errorCode: .cannotConnectToHost))
        XCTAssertTrue(ComputerRequestPolicy.mayTryNextBase(
            method: "POST", idempotent: false, errorCode: .notConnectedToInternet))
        // Timeout or dropped connection could happen after the host accepted it.
        XCTAssertFalse(ComputerRequestPolicy.mayTryNextBase(
            method: "POST", idempotent: false, errorCode: .timedOut))
        XCTAssertFalse(ComputerRequestPolicy.mayTryNextBase(
            method: "POST", idempotent: false, errorCode: .networkConnectionLost))
    }

    func testIdempotentSendMayRetryAnyAddress() {
        XCTAssertTrue(ComputerRequestPolicy.mayTryNextBase(
            method: "POST", idempotent: true, errorCode: .timedOut))
        XCTAssertTrue(ComputerRequestPolicy.mayTryNextBase(
            method: "POST", idempotent: true, errorCode: .networkConnectionLost))
    }

    func testTurnStatusLineCoversSendingLoadingAndReconnecting() {
        XCTAssertEqual(
            ComputerTurnStatus.statusLine(
                phase: "starting_model", reconnecting: false, sending: false,
                hostName: "Beelink", modelName: "Bonsai 9B"),
            "Starting Bonsai 9B on Beelink…"
        )
        XCTAssertNil(ComputerTurnStatus.statusLine(
            phase: "running", reconnecting: false, sending: false,
            hostName: "Beelink", modelName: "Bonsai 9B"))
        XCTAssertEqual(
            ComputerTurnStatus.statusLine(
                phase: nil, reconnecting: false, sending: true,
                hostName: "Beelink", modelName: "Bonsai 9B"),
            "Sending to Beelink…"
        )
        XCTAssertEqual(
            ComputerTurnStatus.statusLine(
                phase: "starting_model", reconnecting: true, sending: false,
                hostName: "Beelink", modelName: "Bonsai 9B"),
            "Reconnecting to Beelink…"
        )
        XCTAssertNil(ComputerTurnStatus.visiblePhase("running"))
        XCTAssertEqual(ComputerTurnStatus.visiblePhase("starting_model"), "starting_model")
        XCTAssertTrue(ComputerTurnStatus.isTerminal("done"))
        XCTAssertTrue(ComputerTurnStatus.isTerminal("error"))
        XCTAssertTrue(ComputerTurnStatus.isTerminal("idle"))
        XCTAssertFalse(ComputerTurnStatus.isTerminal("running"))
    }

    func testStreamRuleIgnoresOtherTurnsAndAcceptsOlderHostFramesWithoutTurnID() {
        XCTAssertTrue(ComputerStreamRule.accepts(frameTurnID: "t1", expectedTurnID: "t1"))
        XCTAssertTrue(ComputerStreamRule.accepts(frameTurnID: nil, expectedTurnID: "t1"))
        XCTAssertTrue(ComputerStreamRule.accepts(frameTurnID: "t1", expectedTurnID: nil))
        XCTAssertFalse(ComputerStreamRule.accepts(frameTurnID: "old", expectedTurnID: "new"))
        XCTAssertEqual(
            ComputerStreamRule.frameTurnID(#"{"text":"hello","turn_id":"turn-2"}"#),
            "turn-2"
        )
        XCTAssertNil(ComputerStreamRule.frameTurnID(#"{"text":"hello"}"#))
        XCTAssertNil(ComputerStreamRule.frameTurnID("not json"))
    }

    func testStreamCursorNeverGoesBackwardsAndBackoffIsBounded() {
        XCTAssertEqual(ComputerStreamRule.nextCursor(current: 12, frameSeq: 13), 13)
        XCTAssertEqual(ComputerStreamRule.nextCursor(current: 12, frameSeq: 4), 12)
        XCTAssertEqual(ComputerStreamRule.backoffSeconds(attempt: 1), 0.5)
        XCTAssertEqual(ComputerStreamRule.backoffSeconds(attempt: 2), 1.0)
        XCTAssertEqual(ComputerStreamRule.backoffSeconds(attempt: 3), 2.0)
        XCTAssertEqual(ComputerStreamRule.backoffSeconds(attempt: 4), 4.0)
        XCTAssertEqual(ComputerStreamRule.backoffSeconds(attempt: 5), 5.0)
        XCTAssertEqual(ComputerStreamRule.backoffSeconds(attempt: 99), 5.0)
    }

    func testStreamStopsRetryingAuthenticationAndMissingThreadErrors() {
        XCTAssertTrue(ComputerStreamRule.shouldStopRetrying(ComputerHostError.unauthorized))
        XCTAssertTrue(ComputerStreamRule.shouldStopRetrying(ComputerHostError.http(404, nil)))
        XCTAssertFalse(ComputerStreamRule.shouldStopRetrying(ComputerHostError.http(500, nil)))
        XCTAssertFalse(ComputerStreamRule.shouldStopRetrying(ComputerHostError.unreachable("offline")))
        XCTAssertFalse(ComputerStreamRule.shouldStopRetrying(CancellationError()))
    }

    func testDecodesCurrentTurnFieldsAndOlderHostWithoutThem() throws {
        let newer = """
        {
          "id": "t1", "title": "Session", "app_preset": "code",
          "workspace_path": "/p", "status": "running",
          "messages": [], "staged_edits": [], "pending_approvals": [],
          "latest_seq": 9, "error": null, "updated_at": 1,
          "plan": [],
          "turn_id": "turn-9", "turn_start_seq": 5, "phase": "starting_model"
        }
        """.data(using: .utf8)!
        let detail = try JSONDecoder().decode(ComputerThreadDetail.self, from: newer)
        XCTAssertEqual(detail.turn_id, "turn-9")
        XCTAssertEqual(detail.turn_start_seq, 5)
        XCTAssertEqual(detail.phase, "starting_model")

        let older = """
        {
          "id": "t2", "title": "Old", "app_preset": "chat",
          "workspace_path": null, "status": "idle",
          "messages": [], "staged_edits": [], "pending_approvals": [],
          "latest_seq": 0, "error": null, "updated_at": 1
        }
        """.data(using: .utf8)!
        let oldDetail = try JSONDecoder().decode(ComputerThreadDetail.self, from: older)
        XCTAssertNil(oldDetail.turn_id)
        XCTAssertNil(oldDetail.turn_start_seq)
        XCTAssertNil(oldDetail.phase)
    }
}
