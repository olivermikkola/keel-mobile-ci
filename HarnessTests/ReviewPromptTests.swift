import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ReviewPromptTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func used(replies: Int, onDays days: Int, from date: Date, _ prompt: ReviewPrompt = ReviewPrompt()) -> ReviewPrompt {
        var prompt = prompt
        for index in 0..<replies {
            prompt.recordReply(at: date.addingTimeInterval(Double(index % days) * 86_400), calendar: calendar)
        }
        return prompt
    }

    func testAManyReplyFirstDayDoesNotAsk() {
        XCTAssertFalse(used(replies: 40, onDays: 1, from: start).shouldAsk(version: "1.3", at: start))
    }

    func testAFewRepliesOnSeveralDaysDoNotAsk() {
        XCTAssertFalse(used(replies: 3, onDays: 3, from: start).shouldAsk(version: "1.3", at: start))
    }

    func testAReturningUserIsAskedOncePerVersionAndNotAgainForFourMonths() throws {
        var prompt = used(replies: 6, onDays: 2, from: start)
        XCTAssertTrue(prompt.shouldAsk(version: "1.3", at: start))
        prompt.recordAsk(version: "1.3", at: start)
        // Survives a relaunch.
        prompt = try JSONDecoder().decode(ReviewPrompt.self, from: JSONEncoder().encode(prompt))
        let soon = start.addingTimeInterval(30 * 86_400), later = start.addingTimeInterval(121 * 86_400)
        XCTAssertFalse(used(replies: 20, onDays: 4, from: soon, prompt).shouldAsk(version: "1.3", at: later))
        XCTAssertFalse(used(replies: 20, onDays: 4, from: soon, prompt).shouldAsk(version: "1.4", at: soon))
        XCTAssertTrue(used(replies: 20, onDays: 4, from: later, prompt).shouldAsk(version: "1.4", at: later))
        XCTAssertFalse(prompt.shouldAsk(version: "1.4", at: later), "Counting starts again after an ask")
    }
}
