import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class QuickAnswerTests: XCTestCase {
    private func problem(_ question: String, model: Bool = true, limit: TimeInterval = 5,
                         write: @escaping @Sendable (String) async throws -> String = { _ in "Fine." }) async -> QuickAnswer.Problem? {
        do { _ = try await QuickAnswer.respond(to: question, modelAvailable: model, timeLimit: limit, write: write); return nil }
        catch { return error as? QuickAnswer.Problem }
    }

    func testTheQuestionReachesTheModelAndMarkdownIsNotReadAloud() async throws {
        let answer = try await QuickAnswer.respond(to: "  Why is the sky blue? ", modelAvailable: true) { prompt in
            guard let parts = ApplePrompt.split(chatML: prompt) else { return "" }
            XCTAssertEqual(parts.prompt, "Why is the sky blue?")
            XCTAssertTrue(parts.instructions.contains("read aloud"))
            return "**Air** scatters blue light the most."
        }
        XCTAssertEqual(answer, "Air scatters blue light the most.")
    }

    func testArithmeticIsExactAndNeedsNoModel() async throws {
        let answer = try await QuickAnswer.respond(to: "What is 17 × 23?", modelAvailable: false) { _ in XCTFail("No model"); return "" }
        XCTAssertEqual(answer, "391")
    }

    func testProblemsAreNamed() async {
        let empty = await problem("  ")
        XCTAssertEqual(empty, .emptyQuestion)
        let long = await problem(String(repeating: "a", count: QuickAnswer.maxQuestionCharacters + 1))
        XCTAssertEqual(long, .tooLong)
        let missing = await problem("Hello?", model: false)
        XCTAssertEqual(missing, .noModel)
        let silent = await problem("Hello?") { _ in "  " }
        XCTAssertEqual(silent, .noAnswer)
    }

    func testASlowModelIsStoppedAtTheLimit() async {
        let started = Date()
        let slow = await problem("Hello?", limit: 0.2) { _ in try await Task.sleep(nanoseconds: 20_000_000_000); return "Late" }
        XCTAssertEqual(slow, .tookTooLong)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }
}
