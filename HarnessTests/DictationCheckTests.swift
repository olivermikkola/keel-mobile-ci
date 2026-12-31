import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class DictationCheckTests: XCTestCase {
    private func heard(_ word: String, _ confidence: Float = 0.9, _ alternatives: [String] = []) -> DictationCheck.Heard {
        .init(word: word, confidence: confidence, alternatives: alternatives)
    }

    func testOnlyTheLeastCertainWordsAreDoubtedInSpokenOrder() {
        let doubts = DictationCheck.doubts(in: [heard("carrot", 0.4), heard("soap", 0.1, ["soup", "Soap", "soup", "so"]), heard("for"),
                                                heard("ate", 0.2), heard("people", 0.3), heard("unrated", 0), heard("4", 0.1)])
        XCTAssertEqual(doubts.map(\.word), ["soap", "ate", "people"])
        XCTAssertEqual(doubts[0].alternatives, ["soup", "so"])
        XCTAssertTrue(DictationCheck.doubts(in: [heard("sure")]).isEmpty)
    }

    func testAPickReplacesTheRightWordAndKeepsTheOthersInPlace() {
        var doubts = DictationCheck.doubts(in: [heard("soap", 0.2, ["soup"]), heard("not"), heard("soap", 0.3, ["soup"])])
        // Typed before dictating, and a longer word that only contains it.
        var text = "soap soapy: soap not soap"
        DictationCheck.replace(doubts[1], with: "soup", in: &text, doubts: &doubts)
        XCTAssertEqual(text, "soap soapy: soap not soup")
        DictationCheck.replace(doubts[0], with: "soup", in: &text, doubts: &doubts)
        XCTAssertEqual(text, "soap soapy: soup not soup")
        XCTAssertTrue(doubts.isEmpty)
    }

    func testADoubtIsGoneWhenItsWordIsGone() {
        let doubt = DictationCheck.Doubt(word: "äiti", alternatives: [], fromEnd: 0)
        XCTAssertNotNil(DictationCheck.range(of: doubt, in: "Soita äiti."))
        XCTAssertNil(DictationCheck.range(of: doubt, in: "Soita äitini"))
        XCTAssertNil(DictationCheck.range(of: doubt, in: ""))
    }

    func testTheUsersWordsComeFirstAndTheListStaysShort() {
        let words = DictationCheck.vocabulary(own: "Beelink, keel\nNorthline Roasters,,", names: (0..<200).map { "Name\($0)" })
        XCTAssertEqual(Array(words.prefix(3)), ["Beelink", "keel", "Northline Roasters"])
        XCTAssertFalse(words.contains("Keel"), "No word twice")
        XCTAssertTrue(words.contains("Codex"))
        XCTAssertEqual(words.count, DictationCheck.maxVocabulary)
    }
}
