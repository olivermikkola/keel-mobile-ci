import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ComputerDecisionsTests: XCTestCase {
    private func approval(_ id: String, tool: String = "run_shell", summary: String = "cargo test") -> ComputerApproval {
        ComputerApproval(id: id, tool: tool, summary: summary, arguments_json: "{}")
    }

    private func edit(
        _ id: String,
        path: String = "src/charge.rs",
        kind: String = "modify",
        status: String = "pending",
        added: Int = 42,
        removed: Int = 11,
        newPath: String? = nil
    ) -> ComputerStagedEdit {
        ComputerStagedEdit(
            id: id, kind: kind, path: path, new_path: newPath, summary: "",
            diff: "", added_lines: added, removed_lines: removed, status: status
        )
    }

    func testEmptyQueueIsEmpty() {
        XCTAssertTrue(ComputerDecisions.pending(approvals: [], edits: []).isEmpty)
        XCTAssertNil(ComputerDecisions.waitingLabel(0))
    }

    func testApprovalsComeBeforeEdits() {
        let queue = ComputerDecisions.pending(
            approvals: [approval("a1"), approval("a2")],
            edits: [edit("e1"), edit("e2")]
        )
        XCTAssertEqual(queue.map(\.kind), [.approval, .approval, .edit, .edit])
        XCTAssertEqual(queue.map(\.id), ["approval-a1", "approval-a2", "edit-e1", "edit-e2"])
    }

    func testOnlyPendingEditsAreDecisions() {
        let queue = ComputerDecisions.pending(
            approvals: [],
            edits: [edit("e1", status: "pending"), edit("e2", status: "applied"), edit("e3", status: "discarded")]
        )
        XCTAssertEqual(queue.map(\.id), ["edit-e1"])
    }

    func testStatusMatchIsCaseInsensitive() {
        XCTAssertEqual(ComputerDecisions.pending(approvals: [], edits: [edit("e1", status: "PENDING")]).count, 1)
    }

    func testApprovalCarriesItsCommandAndEditItsFile() {
        let queue = ComputerDecisions.pending(
            approvals: [approval("a1", tool: "run_shell", summary: "cargo test charge::retry")],
            edits: [edit("e1", path: "src/charge.rs", added: 42, removed: 11)]
        )
        XCTAssertEqual(queue[0].title, "run_shell")
        XCTAssertEqual(queue[0].detail, "cargo test charge::retry")
        XCTAssertNotNil(queue[0].approval)
        XCTAssertNil(queue[0].edit)
        XCTAssertEqual(queue[1].title, "src/charge.rs")
        XCTAssertEqual(queue[1].detail, "Change file · +42 −11")
        XCTAssertNotNil(queue[1].edit)
    }

    func testWaitingLabelWording() {
        XCTAssertEqual(ComputerDecisions.waitingLabel(1), "1 waiting")
        XCTAssertEqual(ComputerDecisions.waitingLabel(3), "3 waiting")
        XCTAssertNil(ComputerDecisions.waitingLabel(0))
    }

    func testBarIsExpandableOnlyWithSeveralDecisions() {
        XCTAssertFalse(ComputerDecisions.isExpandable(0))
        XCTAssertFalse(ComputerDecisions.isExpandable(1))
        XCTAssertTrue(ComputerDecisions.isExpandable(2))
    }

    func testEditVerdicts() {
        XCTAssertEqual(edit("e", kind: "modify", added: 3, removed: 1).verdict, "Change file · +3 −1")
        XCTAssertEqual(edit("e", kind: "create", added: 9, removed: 0).verdict, "New file · +9 −0")
        XCTAssertEqual(edit("e", kind: "delete", added: 0, removed: 7).verdict, "Delete file · +0 −7")
        XCTAssertEqual(edit("e", kind: "rename", newPath: "src/retry.rs").verdict, "Rename to src/retry.rs · +42 −11")
        XCTAssertEqual(edit("e", kind: "rename").verdict, "Rename · +42 −11")
        XCTAssertEqual(edit("e", kind: "something-new").verdict, "Change file · +42 −11")
    }
}