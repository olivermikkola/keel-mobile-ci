import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ThinkingBudgetTests: XCTestCase {
    func testCutsAnOpenThoughtAtTheBudget() {
        var budget = ThinkingBudget(tokens: 4)
        var output = ""
        var cutAt: Int?
        for (index, piece) in ["Let", " me", " list", " them", ":", " 1."].enumerated() {
            output += piece
            if budget.feed(piece, output: output) { cutAt = index; break }
        }
        XCTAssertEqual(cutAt, 3, "cut on the fourth piece")
        XCTAssertEqual(budget.estimatedTokens, 4)
    }

    func testNeverCutsOnceTheModelClosedItsThought() {
        var budget = ThinkingBudget(tokens: 3)
        var output = ""
        for piece in ["Plan.", "</think>", "\n\n", "<tool_call>", "<function=generate_image>", "more", "more"] {
            output += piece
            XCTAssertFalse(budget.feed(piece, output: output), piece)
        }
        XCTAssertTrue(budget.closed)

        var gemma = ThinkingBudget(tokens: 2)
        XCTAssertFalse(gemma.feed("ok</thought>", output: "ok</thought>"))
        XCTAssertFalse(gemma.feed("x", output: "ok</thought>x"))
    }

    /// A runtime that sends many tokens per piece is still caught by length.
    func testLongPiecesCountByCharacters() {
        var budget = ThinkingBudget(tokens: 256)
        let piece = String(repeating: "word ", count: 210) // 1,050 characters, about 263 tokens
        XCTAssertTrue(budget.feed(piece, output: piece))
        XCTAssertEqual(budget.pieces, 1)
        XCTAssertGreaterThanOrEqual(budget.estimatedTokens, 256)
    }

    func testClosingDropsAHalfWrittenTagAndClosesTheThought() {
        XCTAssertEqual(ThinkingBudget.closing("I'll call generate_image.\n</thi"),
                       "I'll call generate_image.\n</think>\n\n")
        XCTAssertEqual(ThinkingBudget.closing("Use image_1.png  \n"), "Use image_1.png\n</think>\n\n")
        XCTAssertEqual(ThinkingBudget.closing("  "), "</think>\n\n")
        // A finished tag inside the thought stays.
        XCTAssertEqual(ThinkingBudget.closing("a <b> c"), "a <b> c\n</think>\n\n")
    }

    /// What the parser sees after a cut: the closed thought, then the call.
    func testACutThoughtFollowedByACallParses() throws {
        let thought = ThinkingBudget.closing("Call 1: path \"image_1.png\". Proceed")
        let call = "<tool_call>\n<function=generate_image>\n<parameter=prompt>\nA cyberpunk city\n</parameter>\n<parameter=path>\nimage_1.png\n</parameter>\n</function>\n</tool_call>"
        let parsed = try XCTUnwrap(try ToolCallParser.parseAll(thought + call, family: .lfm3))
        XCTAssertEqual(parsed.calls.map(\.name), ["generate_image"])
        XCTAssertEqual(parsed.calls.first?.arguments["path"], "image_1.png")
    }
}
