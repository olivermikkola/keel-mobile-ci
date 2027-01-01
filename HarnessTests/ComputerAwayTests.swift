import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ComputerAwayTests: XCTestCase {
    private func thread(
        _ id: String, _ status: String = "idle", approvals: Int = 0, edits: Int? = nil, updated: UInt64 = 50
    ) -> ComputerThreadSummary {
        ComputerThreadSummary(
            id: id, title: id, app_preset: "code", workspace_path: nil, status: status,
            pending_approvals: approvals, message_count: 1, updated_at: updated, pending_edits: edits
        )
    }

    private func digest(_ before: [ComputerThreadSummary], _ after: [ComputerThreadSummary]) -> ComputerAwayDigest? {
        ComputerAway.digest(since: ComputerAwaySnapshot(threads: before, now: 100), threads: after)
    }

    func testWhatNeedsAPersonComesFirst() {
        let result = digest(
            [thread("docs", "running"), thread("api", "running"), thread("tests", "running")],
            [thread("docs", "done", updated: 300), thread("api", "done", edits: 2, updated: 200), thread("tests", "error", updated: 250)]
        )
        XCTAssertEqual(result?.line, "api needs you · tests failed · 1 more")
        XCTAssertEqual(result?.threadID, "api")
    }

    func testNothingNewSaysNothing() {
        let same = [thread("a", "running"), thread("b", "error"), thread("c", "waiting_approval", approvals: 1)]
        XCTAssertNil(digest(same, same))
        XCTAssertNil(digest([thread("a")], [thread("a", updated: 400)]), "A chat used only at the computer")
        XCTAssertNil(digest([], [thread("old", "error", updated: 50)]), "An old session the phone hadn't loaded")
    }

    func testAnApprovalThatAppearedOrASecondOne() {
        XCTAssertEqual(digest([thread("a", "running")], [thread("a", "waiting_approval", approvals: 1)])?.line, "a needs you")
        XCTAssertEqual(digest([thread("a", edits: 1)], [thread("a", edits: 2)])?.line, "a needs you")
        XCTAssertNil(digest([thread("a", edits: 2)], [thread("a", edits: 1)]))
    }

    func testAJobStartedWhileAway() {
        XCTAssertEqual(digest([], [thread("job", "error", updated: 150)])?.line, "job failed")
        XCTAssertEqual(digest([], [thread("job", "done", approvals: 0, edits: 1, updated: 150)])?.line, "job needs you")
    }

    func testTheSnapshotSurvivesBeingSaved() throws {
        let snapshot = ComputerAwaySnapshot(threads: [thread("a", "running", approvals: 1)], now: 7)
        let data = try JSONEncoder().encode(snapshot)
        XCTAssertEqual(try JSONDecoder().decode(ComputerAwaySnapshot.self, from: data), snapshot)
    }
}
