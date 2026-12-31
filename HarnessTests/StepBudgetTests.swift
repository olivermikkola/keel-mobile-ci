import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class StepBudgetTests: XCTestCase {
    func testSmallModelStepsAreCappedAndMayGrowToTheModeLimit() {
        let budget = StepBudget(modeReplyTokens: 2_048, smallModel: true, thinking: false)
        XCTAssertEqual(budget.replyLimit, 1_024)
        XCTAssertEqual(budget.fullReplyLimit, 2_048)
        XCTAssertEqual(budget.stepLimit, 1_024)
    }

    func testThinkingAddsItsBudgetToBothLimits() {
        let budget = StepBudget(modeReplyTokens: 2_048, smallModel: true, thinking: true)
        XCTAssertEqual(budget.replyLimit, 1_024 + AgentPrompt.thinkingBudgetTokens)
        XCTAssertEqual(budget.fullReplyLimit, 2_048 + AgentPrompt.thinkingBudgetTokens)
        XCTAssertEqual(budget.limitAfterThought(thoughtTokens: AgentPrompt.thinkingBudgetTokens), 1_024)
    }

    func testLargerModelsKeepTheModeLimit() {
        let budget = StepBudget(modeReplyTokens: 2_048, smallModel: false, thinking: false)
        XCTAssertEqual(budget.replyLimit, 2_048)
        XCTAssertEqual(budget.fullReplyLimit, 2_048)
    }

    func testSmallModelSizeMatchesTheApp() {
        XCTAssertTrue(StepBudget.isSmallModel(bytes: 1_100_000_000))   // LFM3 1.7B Q4_K_M
        XCTAssertFalse(StepBudget.isSmallModel(bytes: 0))               // unknown size
        XCTAssertFalse(StepBudget.isSmallModel(bytes: 1_800_000_000))
    }

    /// Oliver's 2026-12-17 22:14 recording: LFM3 cut in the middle of create_file.
    func testACallCutAtTheCapIsFinishedOnceUpToTheFullLimit() {
        var budget = StepBudget(modeReplyTokens: 2_048, smallModel: true, thinking: false)
        let cut = "<tool_call>\n<function=create_file>\n<parameter=path>index.html</parameter>\n<parameter=content><html><body>"
        XCTAssertTrue(budget.reachedLimit(1_024))
        XCTAssertEqual(budget.extendForOpenCall(output: cut, tokenCount: 1_024), 1_024)
        XCTAssertEqual(budget.stepLimit, 2_048)
        XCTAssertFalse(budget.reachedLimit(1_500))
        // Only once: at the full limit there is no more room.
        XCTAssertNil(budget.extendForOpenCall(output: cut, tokenCount: 2_048))
        XCTAssertTrue(budget.reachedLimit(2_048))
    }

    /// Oliver's 2026-12-25 screenshot: a whole site in one file stopped at 3.5K of 16K.
    func testAWholePageMayUseTheRoomLeftInTheContext() {
        let cut = "<tool_call>\n<function=create_file>\n<parameter=path>index.html</parameter>\n<parameter=new_text><html>"
        var budget = StepBudget(modeReplyTokens: 2_048, smallModel: true, thinking: false)
        XCTAssertEqual(budget.extendForOpenCall(output: cut, tokenCount: 1_024, contextRoom: 13_000), StepBudget.fileStepTokens - 1_024)
        XCTAssertFalse(budget.reachedLimit(5_000))
        XCTAssertNil(budget.extendForOpenCall(output: cut, tokenCount: StepBudget.fileStepTokens, contextRoom: 6_000))
        // Never past the context.
        var tight = StepBudget(modeReplyTokens: 2_048, smallModel: true, thinking: false)
        XCTAssertEqual(tight.extendForOpenCall(output: cut, tokenCount: 1_024, contextRoom: 1_000), 1_000 - StepBudget.contextMargin)
        var full = StepBudget(modeReplyTokens: 2_048, smallModel: true, thinking: false)
        XCTAssertNil(full.extendForOpenCall(output: cut, tokenCount: 1_024, contextRoom: 100))
        // A reading step has no file to finish.
        var reading = StepBudget(modeReplyTokens: 512, smallModel: false, thinking: false)
        XCTAssertNil(reading.extendForOpenCall(output: cut, tokenCount: 512, contextRoom: 13_000))
    }

    func testAnOpenCodeBlockIsFinishedButAClosedOneIsNot() {
        var open = StepBudget(modeReplyTokens: 2_048, smallModel: true, thinking: false)
        XCTAssertNotNil(open.extendForOpenCall(output: "Here:\n```html\n<html>", tokenCount: 1_024, contextRoom: 13_000))
        var closed = StepBudget(modeReplyTokens: 2_048, smallModel: true, thinking: false)
        XCTAssertNil(closed.extendForOpenCall(output: "Here:\n```html\n<html>\n```\nAnd then", tokenCount: 1_024, contextRoom: 13_000))
    }

    func testASmallContextLowersTheFirstLimitOnly() {
        var tight = StepBudget(modeReplyTokens: 2_048, smallModel: false, thinking: false, contextTokens: 4_096)
        XCTAssertEqual(tight.replyLimit, 1_024)
        // A file it started may still use what is left of the window.
        XCTAssertEqual(tight.extendForOpenCall(output: "```html\n<html>", tokenCount: 1_024, contextRoom: 1_200), 1_200 - StepBudget.contextMargin)
        for context in [8_192, 16_384, 32_768] {
            XCTAssertEqual(StepBudget(modeReplyTokens: 2_048, smallModel: false, thinking: false, contextTokens: context),
                           StepBudget(modeReplyTokens: 2_048, smallModel: false, thinking: false))
        }
    }

    func testProseAtTheCapIsNotExtended() {
        var budget = StepBudget(modeReplyTokens: 2_048, smallModel: true, thinking: false)
        XCTAssertNil(budget.extendForOpenCall(output: "Here is a long answer that never ends", tokenCount: 1_024))
        XCTAssertNil(budget.extendForOpenCall(output: "<tool_call><function=x>", tokenCount: 1_024, stoppedEarly: true))
        XCTAssertNil(budget.extendForOpenCall(output: "<tool_call><function=x>", tokenCount: 900))
        XCTAssertEqual(budget.stepLimit, 1_024)
    }

    /// Oliver's 2026-12-17 17:14 recording: LFM3 wrote all 14 calls inside <think>.
    func testAStepThatThinksUntilTheCapIsRedoneWithoutThinking() {
        let budget = StepBudget(modeReplyTokens: 2_048, smallModel: true, thinking: true)
        let thought = "<think>\nCall1: {\"path\": \"/workspace/image1.png\"}"
        XCTAssertTrue(budget.shouldRedoWithoutThinking(thinking: true, output: thought, tokenCount: budget.replyLimit))
        XCTAssertFalse(budget.shouldRedoWithoutThinking(thinking: false, output: thought, tokenCount: budget.replyLimit))
        XCTAssertFalse(budget.shouldRedoWithoutThinking(thinking: true, output: thought, tokenCount: 400))
        XCTAssertFalse(budget.shouldRedoWithoutThinking(thinking: true, output: thought + "</think>\nOK", tokenCount: budget.replyLimit))
    }
}
