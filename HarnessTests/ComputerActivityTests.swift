import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ComputerActivityTests: XCTestCase {
    private func started(_ rows: [ComputerActivityRow], _ name: String, _ summary: String, id: String = "a1") -> [ComputerActivityRow] {
        ComputerActivity.started(rows, id: id, name: name, summary: summary)
    }

    func testStartAppendsARunningRow() {
        let rows = started([], "read_file", "read_file src/charge.rs")
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows[0].running)
        XCTAssertEqual(rows[0].summary, "read_file src/charge.rs")
        XCTAssertNil(rows[0].durationMS)
    }

    func testResultClosesTheNewestMatchingRow() {
        var rows = started([], "read_file", "read_file a.rs", id: "a1")
        rows = started(rows, "search_files", "search_files retry", id: "a2")
        rows = ComputerActivity.finished(rows, name: "read_file", summary: nil, durationMS: 84, failed: false)
        XCTAssertFalse(rows[0].running)
        XCTAssertEqual(rows[0].durationMS, 84)
        XCTAssertTrue(rows[1].running, "An unrelated running row is untouched")
    }

    func testResultWithoutAStartIsKeptAsAFinishedRow() {
        let rows = ComputerActivity.finished([], name: "run_shell", summary: "run_shell cargo test", durationMS: 1_200, failed: true)
        XCTAssertEqual(rows.count, 1)
        XCTAssertFalse(rows[0].running)
        XCTAssertTrue(rows[0].failed)
        XCTAssertEqual(rows[0].summary, "run_shell cargo test")
    }

    func testResultCanSupplyABetterSummary() {
        var rows = started([], "read_file", "read_file", id: "a1")
        rows = ComputerActivity.finished(rows, name: "read_file", summary: "read_file src/charge.rs", durationMS: 12, failed: false)
        XCTAssertEqual(rows[0].summary, "read_file src/charge.rs")
    }

    func testLogStopsGrowingPastTheLimit() {
        var rows: [ComputerActivityRow] = []
        for index in 0..<(ComputerActivity.limit + 5) {
            rows = started(rows, "read_file", "read_file \(index)", id: "a\(index)")
        }
        XCTAssertEqual(rows.count, ComputerActivity.limit)
        // The oldest are dropped, the newest kept.
        XCTAssertEqual(rows.last?.summary, "read_file \(ComputerActivity.limit + 4)")
        XCTAssertEqual(rows.first?.summary, "read_file 5")
    }

    func testCollapsedShowsTheNewestThree() {
        var rows: [ComputerActivityRow] = []
        for index in 0..<7 {
            rows = started(rows, "read_file", "read_file \(index)", id: "a\(index)")
        }
        let shown = ComputerActivity.collapsed(rows)
        XCTAssertEqual(shown.count, 3)
        XCTAssertEqual(shown.last?.summary, "read_file 6")
        XCTAssertEqual(shown.first?.summary, "read_file 4")
        XCTAssertEqual(ComputerActivity.collapsed([]).count, 0)
    }

    func testSummaryLineStatesWhatIsHappening() {
        XCTAssertNil(ComputerActivity.summaryLine([]))
        let done = [ComputerActivityRow(id: "1", name: "read_file", summary: "read_file a", durationMS: 5, failed: false, running: false)]
        XCTAssertEqual(ComputerActivity.summaryLine(done), "1 step")
        var running = done
        running.append(ComputerActivityRow(id: "2", name: "run_shell", summary: "run_shell x", running: true))
        XCTAssertEqual(ComputerActivity.summaryLine(running), "2 steps · running")
        let failed = [ComputerActivityRow(id: "1", name: "run_shell", summary: "run_shell x", durationMS: 5, failed: true, running: false)]
        XCTAssertEqual(ComputerActivity.summaryLine(failed), "1 step · something failed")
    }

    func testDurationsReadAtTheRightScale() {
        XCTAssertEqual(ComputerActivity.durationText(84), "84ms")
        XCTAssertEqual(ComputerActivity.durationText(999), "999ms")
        XCTAssertEqual(ComputerActivity.durationText(1_400), "1.4s")
        XCTAssertEqual(ComputerActivity.durationText(9_900), "9.9s")
        XCTAssertEqual(ComputerActivity.durationText(12_000), "12s")
        XCTAssertNil(ComputerActivity.durationText(nil))
        XCTAssertNil(ComputerActivity.durationText(-1))
    }

    func testLateFinishedRowsKeepUniqueIDsAtLimit() {
        var rows: [ComputerActivityRow] = []
        for i in 0..<(ComputerActivity.limit + 5) {
            rows = ComputerActivity.finished(rows, name: "tool_\(i)", summary: nil, durationMS: 5, failed: false)
        }
        XCTAssertEqual(rows.count, ComputerActivity.limit)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
    }

    func testAFinishedRowKeepsItsResult() {
        var rows = started([], "run_shell", "run_shell ls")
        XCTAssertNil(rows[0].result)
        rows = ComputerActivity.finished(rows, name: "run_shell", summary: nil, durationMS: 1_400, failed: true, result: "a.txt\n")
        XCTAssertEqual(rows[0].result, "a.txt\n")
        XCTAssertEqual(ComputerActivity.outcome(rows[0]), "Failed in 1.4s")
        rows = ComputerActivity.finished([], name: "ls", summary: nil, durationMS: nil, failed: false, result: " \n")
        XCTAssertNil(rows[0].result, "An empty result has nothing to open")
    }

    func testAHugeResultIsCutAndSaysSo() {
        let row = ComputerActivityRow(id: "a", name: "x", summary: "x", result: String(repeating: "x", count: 50_000))
        XCTAssertEqual(row.result?.hasSuffix("The rest is on the computer."), true)
        XCTAssertLessThan(row.result?.count ?? 0, 20_100)
    }

    /// The shape Keel Desktop saves: `UiToolLog` with any JSON as arguments.
    func testAFinishedSessionShowsItsLastStepsFromTheSavedReply() throws {
        let json = #"""
        [{"id":"m1","role":"user","content":"Go","thinking":null,"tool_calls":[],"status":"done"},
         {"id":"m2","role":"assistant","content":"Done","thinking":null,"status":"done","tool_calls":[
           {"name":"read_file","arguments":{"path":"src/a.rs","limit":20},"result":"fn main() {}","is_error":false,"edit_id":null},
           {"name":"run_shell","arguments":{"command":"cargo  test\n--all"},"result":"error: 1 failed","is_error":true},
           {"name":"todo_write","arguments":null,"result":null,"is_error":false}]}]
        """#
        let messages = try JSONDecoder().decode([ComputerMessage].self, from: Data(json.utf8))
        let rows = ComputerActivity.saved(messages)
        XCTAssertEqual(rows.map(\.summary), ["read_file src/a.rs", "run_shell cargo test --all", "todo_write"])
        XCTAssertEqual(rows.map(\.failed), [false, true, false])
        XCTAssertEqual(rows.map(\.result), ["fn main() {}", "error: 1 failed", nil])
        XCTAssertFalse(rows.contains(where: \.running))
        XCTAssertTrue(ComputerActivity.saved(Array(messages.prefix(1))).isEmpty)
    }
}
