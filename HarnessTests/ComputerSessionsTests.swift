import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ComputerSessionsTests: XCTestCase {
    private let now: UInt64 = 1_700_000_000

    private func thread(
        id: String = "t1",
        title: String = "api-migration",
        preset: String = "code",
        folder: String? = "/Users/oliver/src/api",
        status: String = "idle",
        approvals: Int = 0,
        edits: Int? = nil,
        branch: String? = nil,
        messages: Int = 4,
        age: UInt64 = 0
    ) -> ComputerThreadSummary {
        ComputerThreadSummary(
            id: id,
            title: title,
            app_preset: preset,
            workspace_path: folder,
            status: status,
            pending_approvals: approvals,
            message_count: messages,
            updated_at: now - age,
            branch: branch,
            pending_edits: edits
        )
    }

    // MARK: - Ordering

    func testOrdersNeedsYouThenFailedThenRunningThenIdle() {
        let threads = [
            thread(id: "idle", title: "docs", status: "idle", age: 10),
            thread(id: "running", title: "tests", status: "running", age: 990),
            thread(id: "failed", title: "build", status: "error", age: 5),
            thread(id: "needs", title: "charge", status: "waiting_approval", age: 4_000),
        ]
        XCTAssertEqual(ComputerSessions.rows(from: threads, now: now).map(\.id),
                       ["needs", "failed", "running", "idle"])
    }

    func testNewestFirstInsideAGroupAndTitleBreaksTies() {
        let threads = [
            thread(id: "old", title: "a", status: "running", age: 900),
            thread(id: "new", title: "z", status: "running", age: 10),
            thread(id: "tieA", title: "Alpha", status: "running", age: 60),
            thread(id: "tieB", title: "beta", status: "running", age: 60),
        ]
        XCTAssertEqual(ComputerSessions.rows(from: threads, now: now).map(\.id),
                       ["new", "tieA", "tieB", "old"])
    }

    func testEmptyListStaysEmpty() {
        XCTAssertTrue(ComputerSessions.rows(from: [], now: now).isEmpty)
    }

    // MARK: - Status

    func testPendingApprovalOutranksAQuietStatus() {
        let row = ComputerSessions.row(thread(status: "idle", approvals: 2), now: now)
        XCTAssertEqual(row.state, .needsYou)
        XCTAssertEqual(row.statusWord, "Needs you")
        XCTAssertEqual(row.pendingApprovals, 2)
    }

    func testWaitingApprovalStatusAlsoReadsAsNeedsYou() {
        let row = ComputerSessions.row(thread(status: "waiting_approval"), now: now)
        XCTAssertEqual(row.state, .needsYou)
        XCTAssertEqual(row.statusWord, "Needs you")
    }

    func testStatusWords() {
        XCTAssertEqual(ComputerSessions.row(thread(status: "running"), now: now).statusWord, "Running")
        XCTAssertEqual(ComputerSessions.row(thread(status: "error"), now: now).statusWord, "Failed")
        XCTAssertEqual(ComputerSessions.row(thread(status: "done"), now: now).statusWord, "Done")
        // An ordinary idle session says nothing: the list would be all labels.
        XCTAssertNil(ComputerSessions.row(thread(status: "idle"), now: now).statusWord)
        XCTAssertEqual(ComputerSessions.row(thread(status: "idle"), now: now).state, .idle)
    }

    func testUnknownStatusIsQuietRatherThanInvented() {
        let row = ComputerSessions.row(thread(status: "compacting"), now: now)
        XCTAssertEqual(row.state, .idle)
        XCTAssertNil(row.statusWord)
    }

    // MARK: - Decisions beyond approvals

    func testStagedEditsAreADecisionToo() {
        let row = ComputerSessions.row(thread(status: "idle", edits: 3), now: now)
        XCTAssertEqual(row.state, .needsYou)
        XCTAssertEqual(row.statusWord, "3 edits to review")
        XCTAssertEqual(row.pendingEdits, 3)
    }

    func testOneStagedEditReadsAsSingular() {
        XCTAssertEqual(ComputerSessions.row(thread(edits: 1), now: now).statusWord, "1 edit to review")
    }

    func testAnApprovalOutranksStagedEdits() {
        let row = ComputerSessions.row(thread(approvals: 1, edits: 2), now: now)
        XCTAssertEqual(row.statusWord, "Needs you")
    }

    func testOlderHostWithoutTheFieldStaysQuiet() {
        // JSON from a host before 0.8.5 has no pending_edits: nil, not a crash.
        let row = ComputerSessions.row(thread(edits: nil), now: now)
        XCTAssertEqual(row.state, .idle)
        XCTAssertEqual(row.pendingEdits, 0)
    }

    func testEditsSortAheadOfRunningWork() {
        let threads = [
            thread(id: "running", title: "docs", status: "running", age: 5),
            thread(id: "edits", title: "charge", edits: 1, age: 900),
        ]
        XCTAssertEqual(ComputerSessions.rows(from: threads, now: now).map(\.id), ["edits", "running"])
    }

    // MARK: - Facts and title

    func testFactNamesPresetAndFolder() {
        XCTAssertEqual(ComputerSessions.row(thread(preset: "code", folder: "/Users/o/src/api"), now: now).fact,
                       "Code · api")
        XCTAssertEqual(ComputerSessions.row(thread(preset: "general", folder: "/tmp/work"), now: now).fact,
                       "Work · work")
        XCTAssertEqual(ComputerSessions.row(thread(preset: "chat", folder: nil, messages: 1), now: now).fact,
                       "Chat · 1 message")
        XCTAssertEqual(ComputerSessions.row(thread(preset: "chat", folder: nil, messages: 7), now: now).fact,
                       "Chat · 7 messages")
        XCTAssertEqual(ComputerSessions.row(thread(preset: "chat", folder: nil, messages: 0), now: now).fact,
                       "Chat")
    }

    func testFactShowsTheBranchWhenTheHostReportsOne() {
        XCTAssertEqual(
            ComputerSessions.row(thread(preset: "code", folder: "/Users/o/src/api", branch: "feat/retry"), now: now).fact,
            "Code · api · feat/retry"
        )
        // No checkout, no branch: the fact stays short rather than showing an empty slot.
        XCTAssertEqual(
            ComputerSessions.row(thread(preset: "code", folder: "/Users/o/src/api", branch: ""), now: now).fact,
            "Code · api"
        )
    }

    func testBlankTitleFallsBackToThePreset() {
        XCTAssertEqual(ComputerSessions.row(thread(title: "   ", preset: "general"), now: now).title, "Work")
        XCTAssertEqual(ComputerSessions.row(thread(title: "", preset: "code"), now: now).title, "Code")
    }

    // MARK: - Ages

    func testAgeBuckets() {
        XCTAssertEqual(ComputerSessions.age(updatedAt: now, now: now), "now")
        XCTAssertEqual(ComputerSessions.age(updatedAt: now - 59, now: now), "now")
        XCTAssertEqual(ComputerSessions.age(updatedAt: now - 60, now: now), "1m")
        XCTAssertEqual(ComputerSessions.age(updatedAt: now - 4 * 60, now: now), "4m")
        XCTAssertEqual(ComputerSessions.age(updatedAt: now - 59 * 60, now: now), "59m")
        XCTAssertEqual(ComputerSessions.age(updatedAt: now - 3 * 3_600, now: now), "3h")
        XCTAssertEqual(ComputerSessions.age(updatedAt: now - 2 * 86_400, now: now), "2d")
        XCTAssertEqual(ComputerSessions.age(updatedAt: now - 21 * 86_400, now: now), "3w")
    }

    func testFutureOrMissingTimestampReadsAsNow() {
        XCTAssertEqual(ComputerSessions.age(updatedAt: now + 500, now: now), "now")
        XCTAssertEqual(ComputerSessions.age(updatedAt: 0, now: now), "now")
    }

    // MARK: - Machine state line

    func testStateLineWhileOnline() {
        XCTAssertEqual(ComputerSessions.stateLine(online: true, lastSeen: nil, now: now, sessions: 0, waiting: 0),
                       "Online · no sessions")
        XCTAssertEqual(ComputerSessions.stateLine(online: true, lastSeen: nil, now: now, sessions: 1, waiting: 0),
                       "Online · 1 session")
        XCTAssertEqual(ComputerSessions.stateLine(online: true, lastSeen: nil, now: now, sessions: 3, waiting: 0),
                       "Online · 3 sessions")
        XCTAssertEqual(ComputerSessions.stateLine(online: true, lastSeen: nil, now: now, sessions: 3, waiting: 2),
                       "Online · 2 waiting")
    }

    func testStateLineWhileAwaySaysWhenItWasLastSeen() {
        XCTAssertEqual(ComputerSessions.stateLine(online: false, lastSeen: now - 720, now: now, sessions: 2, waiting: 0),
                       "Asleep · 12m")
        XCTAssertEqual(ComputerSessions.stateLine(online: false, lastSeen: now - 3 * 3_600, now: now, sessions: 0, waiting: 0),
                       "Asleep · 3h")
        // Never paired-and-reachable, so make no claim about sleep.
        XCTAssertEqual(ComputerSessions.stateLine(online: false, lastSeen: nil, now: now, sessions: 0, waiting: 0),
                       "Offline")
    }
}
