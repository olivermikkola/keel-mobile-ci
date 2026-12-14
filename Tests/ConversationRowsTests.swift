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
}
