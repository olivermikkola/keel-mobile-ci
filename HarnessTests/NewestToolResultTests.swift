import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

/// The result the model just asked for must be in its next prompt.
///
/// These grow a chat with the numbers the app uses: the read size for the
/// context (`ReadBudget`) and the space LocalChat keeps free in Work mode
/// (`HarnessBridge.reservedPromptTokens` + the step's reply limit + photos).
/// Until 2026-12-27 the first three steps had no protection: at 8K the second
/// file read was replaced by a note telling the model not to read it again.
final class NewestToolResultTests: XCTestCase {
    private struct Setup {
        var name: String
        var context: Int
        var extra = 0
        var small = false
        var thinking = false

        var reserved: Int {
            1_536 + StepBudget(modeReplyTokens: AgentPrompt.writingReplyTokens, smallModel: small, thinking: thinking, contextTokens: context).replyLimit + extra
        }
    }

    private let setups = [
        Setup(name: "4K", context: 4_096),
        Setup(name: "8K", context: 8_192),
        Setup(name: "8K small model", context: 8_192, small: true),
        Setup(name: "8K thinking", context: 8_192, thinking: true),
        Setup(name: "8K photo", context: 8_192, extra: 1_024),
        Setup(name: "8K photo + thinking", context: 8_192, extra: 1_024, thinking: true),
        Setup(name: "16K", context: 16_384),
        Setup(name: "16K photo + thinking", context: 16_384, extra: 1_024, thinking: true),
        Setup(name: "32K", context: 32_768),
    ]

    private func call(_ step: Int) -> HarnessMessage {
        .init(.assistant, "<tool_call>\n<function=read_file>\n<parameter=path>file\(step).swift</parameter>\n</function>\n</tool_call>")
    }

    private func result(_ step: Int, chars: Int) -> HarnessMessage {
        let head = "file\(step).swift START\n", end = "\nfile\(step).swift END"
        return .init(.tool, head + String(repeating: "x", count: chars - head.count - end.count) + end)
    }

    func testTheNewestCallAndResultReachTheNextPrompt() {
        for setup in setups {
            var sticky = StickyCompaction(maxContextTokens: setup.context)
            let chars = ReadBudget.bytes(contextSize: UInt32(setup.context))
            let room = sticky.budget.compactionThresholdTokens - setup.reserved
            var history = [HarnessMessage(.user, "Find the bug in these files")]
            var lost: [Int] = [], shortened: [Int] = [], rereads = 0, worst = 0, readAgain = 0
            var previous: [HarnessMessage]?
            for step in 1...20 {
                history += [call(step), result(step, chars: chars)]
                let sent = sticky.prompt(history, reservedTokens: setup.reserved)
                let newest = sent.last
                if !sent.contains(call(step)) || newest?.role != .tool
                    || newest?.text.hasPrefix("file\(step).swift START") != true || newest?.text.hasSuffix("file\(step).swift END") != true {
                    lost.append(step)
                } else if newest != history.last { shortened.append(step) }
                if let previous, !sent.starts(with: previous) { rereads += 1 }
                let same = zip(previous ?? [], sent).prefix { $0 == $1 }.count
                readAgain += sticky.budget.estimate(Array(sent.dropFirst(same)))
                previous = sent
                worst = max(worst, sticky.budget.estimate(sent))
            }
            print("NEWEST \(setup.name): room \(room), one read \(chars / 4)+ tokens, lost \(lost), shortened \(shortened.count)/20, rereads \(rereads)/20, tokens to read \(readAgain), worst \(worst)")
            XCTAssertEqual(lost, [], "\(setup.name): the newest result is missing from the prompt at these steps")
            XCTAssertLessThanOrEqual(worst, room, "\(setup.name): the prompt must still fit")
            // Shortened only when it cannot fit on its own.
            if sticky.budget.estimate(Array(history.prefix(3))) <= room {
                XCTAssertEqual(shortened, [], "\(setup.name): there was room for the whole result")
            }
        }
    }

    /// With small results the prompt grows by appending; a fold is rare.
    func testSmallResultsKeepThePromptPrefixInWorkMode() {
        for setup in setups where setup.extra == 0 && setup.context >= 8_192 {
            var sticky = StickyCompaction(maxContextTokens: setup.context)
            var history = [HarnessMessage(.user, "Tidy the project")]
            var previous: [HarnessMessage]?
            var rereads = 0
            for step in 1...30 {
                history += [call(step), result(step, chars: 500)]
                let sent = sticky.prompt(history, reservedTokens: setup.reserved)
                if let previous, !sent.starts(with: previous) { rereads += 1 }
                previous = sent
            }
            print("PREFIX \(setup.name): rereads \(rereads)/30")
            XCTAssertLessThanOrEqual(rereads, 6, setup.name)
        }
    }

    /// Several calls in one step: every result of that step is the newest.
    func testAllResultsOfTheNewestStepAreKept() {
        var messages = [HarnessMessage(.user, "Compare the files")]
        for step in 1...2 { messages += [call(step), result(step, chars: 6_000)] }
        let newest = [call(3), result(3, chars: 2_000), result(4, chars: 2_000), result(5, chars: 2_000)]
        messages += newest
        ContextBudget(maxContextTokens: 8_192, style: .stablePrefix).compact(&messages, reservedTokens: 1_536 + 2_048)
        XCTAssertEqual(Array(messages.suffix(4)), newest)
    }

    /// Nothing left for the chat: the newest result is cut short, never removed.
    func testTheNewestResultSurvivesEvenWithoutRoom() {
        var messages = [HarnessMessage(.user, "Read it"), call(1), result(1, chars: 6_000)]
        ContextBudget(maxContextTokens: 4_096, style: .stablePrefix).compact(&messages, reservedTokens: 1_536 + 2_048)
        guard messages.count == 3 else { return XCTFail("the newest step was folded: \(messages.map(\.role))") }
        XCTAssertEqual(messages[1], call(1))
        XCTAssertTrue(messages[2].text.hasPrefix("file1.swift START"))
        XCTAssertLessThan(messages[2].text.count, 1_200)
    }

    /// Work mode on a 4K window: the prompt and the reply fit together, with a
    /// file read in the chat (the runtime refuses prompt + limit >= context).
    func testAWorkRequestWithAFileReadFitsA4KContext() {
        var sticky = StickyCompaction(maxContextTokens: 4_096)
        let limit = StepBudget(modeReplyTokens: AgentPrompt.writingReplyTokens, smallModel: false, thinking: false, contextTokens: 4_096).replyLimit
        let history = [HarnessMessage(.user, "Read it"), call(1), result(1, chars: 6_000)]
        let sent = sticky.prompt(history, reservedTokens: 1_536 + limit)
        let system = sticky.budget.estimate(HarnessMessage(.user, AgentPrompt.local()))
        let total = system + sticky.budget.estimate(sent) + limit
        print("4K WORK: system \(system) + chat \(sticky.budget.estimate(sent)) + reply \(limit) = \(total) of 4096")
        XCTAssertLessThan(total, 4_096)
        XCTAssertEqual(sent.last?.role, .tool)
    }
}
