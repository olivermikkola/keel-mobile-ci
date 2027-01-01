import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class QuickArithmeticTests: XCTestCase {
    func testBasicRequestsAreEvaluatedWithoutModelOutput() {
        XCTAssertEqual(QuickArithmetic.answer("What is 17 times 23? Reply with just the number."), "391")
        XCTAssertEqual(QuickArithmetic.answer("What is 17*23? Reply with just the number"), "391")
        XCTAssertEqual(QuickArithmetic.answer("0.1 + 0.2"), "0.3")
        XCTAssertEqual(QuickArithmetic.answer("Calculate -4 − -6"), "2")
        XCTAssertEqual(QuickArithmetic.answer("what’s 15 divided by 4?"), "3.75")
        XCTAssertEqual(QuickArithmetic.answer("17 x 23="), "391")
        XCTAssertEqual(QuickArithmetic.answer("1 / 3"), "≈ 0.3333333333")
        XCTAssertEqual(QuickArithmetic.answer("2 ÷ 0"), "Cannot divide by zero.")
        XCTAssertEqual(QuickArithmetic.answer("Paljonko on 17 × 23?"), "391")
        XCTAssertEqual(QuickArithmetic.answer("Laske 4 + 6"), "10")
        XCTAssertEqual(QuickArithmetic.answer("¿Cuánto es 17 × 23?"), "391")
        XCTAssertEqual(QuickArithmetic.answer("Was ist 17 × 23?"), "391")
        XCTAssertEqual(QuickArithmetic.answer("Combien font 17 × 23\u{00A0}?"), "391", "French has a space before the question mark")
        XCTAssertEqual(QuickArithmetic.answer("2.5/10"), "0.25")
        XCTAssertEqual(QuickArithmetic.answer("5-1.25"), "3.75")
        XCTAssertEqual(QuickArithmetic.answer("10/2.50"), "4")
    }

    func testLargeIntegerProductsAreExactAndDivisionByZeroInParenthesesIsCaught() {
        XCTAssertEqual(
            QuickArithmetic.answer("999999999999999 * 999999999999999"),
            "999999999999998000000000000001"
        )
        XCTAssertEqual(
            QuickArithmetic.answer("What is 999999999999999 × 999999999999999?"),
            "999999999999998000000000000001"
        )
        XCTAssertEqual(
            QuickArithmetic.answer("999999999999999999 * 999999999999999999"),
            "999999999999999998000000000000000001"
        )
        XCTAssertEqual(QuickArithmetic.answer("-1000000000000 * 1000000000000"), "-1000000000000000000000000")
        // Over 18 digits per operand falls through rather than silently overflowing Decimal.
        XCTAssertNil(QuickArithmetic.answer("1000000000000000000 * 1000000000000000000"))
        // Parenthesized division by zero returns directly without calling the model.
        XCTAssertEqual(QuickArithmetic.answer("((12.5 * 4) / (3 - 3)) + 1"), "Cannot divide by zero.")
        XCTAssertEqual(QuickArithmetic.answer("((12.5 × 4) ÷ (3 − 3)) + 1?"), "Cannot divide by zero.")
    }

    func testRequestsWithOtherWorkFallThroughToTheModel() {
        for input in ["Explain how to calculate 17 × 23", "Use 17*23 to write a note", "17*23 plus 42",
                      "19*4 and write result to my file", "1234567890 + 1", "17*23\nplease explain",
                      "2027-01", "2027-01-01?", "2027-01-01.", "What is 2027-01-01?", "555-1234", "+358401234567"] {
            XCTAssertNil(QuickArithmetic.answer(input), input)
        }
    }
}
