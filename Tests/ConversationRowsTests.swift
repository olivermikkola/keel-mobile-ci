import XCTest
@testable import KeelMobile

final class ConversationRowsTests: XCTestCase {
    func testRoutineStepsCollapseButResultsAndRefusalsRemain() {
        let messages = [ChatMessage(role: "user", text: "Summarize my notes"),
                        ChatMessage(role: "tool", text: "1", note: "Read", activity: "List"),
                        ChatMessage(role: "tool", text: "2", note: "Read", activity: "Read notes"),
                        ChatMessage(role: "tool", text: "3", note: "Not sent", activity: "Search"),
                        ChatMessage(role: "tool", text: "4", note: "Error", activity: "Open"),
                        ChatMessage(role: "assistant", text: "Summary")]
        let rows = ConversationRow.make(messages, compact: true)
        XCTAssertEqual(rows.map(\.first.text), ["Summarize my notes", "1", "3", "4", "Summary"])
        XCTAssertEqual(rows[1].steps.map(\.text), ["1", "2"])
        XCTAssertEqual(ConversationRow.make(messages, compact: false).count, messages.count)
    }

    func testCreationHintIsContextual() {
        XCTAssertTrue(ConversationRow.suggestsCreation("Make me a CSV."))
        XCTAssertTrue(ConversationRow.suggestsCreation("Build a 3D model"))
        XCTAssertFalse(ConversationRow.suggestsCreation("What is HTML?"))
    }

    func testSupersededLocalDraftsCollapseIntoActivityKeepingOnlyLatestCard() throws {
        func htmlDraft(_ html: String, path: String = "moesystems.html") throws -> ChatMessage {
            let proposal = try ProposedFileEdit(
                snapshot: .localFiles,
                path: path,
                originalBlobSHA: ProposedFileEdit.emptyBlobSHA,
                before: "",
                oldText: "",
                newText: html,
                kind: .create
            )
            return ChatMessage(
                role: "tool",
                text: "Saved for review: \(path)",
                note: "Completed",
                activity: "Ran a shell command",
                edit: TaskFileEdit(proposal: proposal)
            )
        }
        let d1 = try htmlDraft("<html><body>v1</body></html>")
        let d2 = try htmlDraft("<html><body>v2</body></html>")
        let d3 = try htmlDraft("<html><body>v3</body></html>")
        let rejected = ChatMessage(role: "assistant", text: "<=><=>Tur,</tool_call>", note: "Rejected", isToolCall: true)
        let messages = [
            ChatMessage(role: "user", text: "Research moesystems"),
            rejected,
            d1,
            d2,
            d3,
            ChatMessage(role: "assistant", text: "Done")
        ]
        let rows = ConversationRow.make(messages, compact: true)
        // Expected: user, collapsed Activity (d1 + d2), latest card (d3), assistant.
        // Rejected tool call row is hidden.
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows[1].steps.map(\.id), [d1.id, d2.id])
        XCTAssertEqual(rows[2].first.id, d3.id)
        XCTAssertTrue(rows[2].steps.isEmpty)
        XCTAssertEqual(rows[3].first.text, "Done")
    }
}
