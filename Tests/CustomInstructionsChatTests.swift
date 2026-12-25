import XCTest
@testable import KeelMobile

@MainActor
final class CustomInstructionsChatTests: XCTestCase {
    private actor Recorder: LocalGenerating {
        var requests: [LocalGenerationRequest] = []
        let reply: String
        init(reply: String = "Short answer.") { self.reply = reply }
        func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                      onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
            requests.append(request)
            onText(reply)
            return 12
        }
    }

    /// First step: an unfinished thought that uses the whole cap. Then an answer.
    private actor OverThinker: LocalGenerating {
        var requests: [LocalGenerationRequest] = []
        func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                      onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
            requests.append(request)
            if requests.count == 1 {
                onText("Call1: {\"path\": \"/workspace/image1.png\", \"prompt\": \"A cyberpunk")
                return request.limit
            }
            onText("Final concise answer.")
            return 4
        }
    }

    /// Thinks forever unless stopped, one numbered piece at a time. Then answers.
    private actor EndlessThinker: LocalGenerating {
        var requests: [LocalGenerationRequest] = []
        var firstPassPieces = 0
        func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                      onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
            requests.append(request)
            if requests.count == 1 {
                for index in 0..<request.limit {
                    if cancellation.isCancelled { return index }
                    onText(" w\(index)")
                    firstPassPieces = index + 1
                    try await Task.sleep(nanoseconds: 1_000_000)
                }
                return request.limit
            }
            onText("Final concise answer.")
            return 4
        }
    }

    private func tempTranscript() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("keel-customize-tests-\(UUID().uuidString)")
            .appendingPathComponent("chat.json")
    }

    private func wait(_ chat: LocalChat) async throws {
        for _ in 0..<200 {
            if !chat.running { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Chat did not finish")
    }

    func testStandingInstructionsAndThinkingPersistAndRenderIntoPrompt() async throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let recorder = Recorder(reply: "Reasoning step first.\n</think>\n\nFinal concise answer.")
        let chat = LocalChat(transcript: path, generator: recorder)
        XCTAssertTrue(chat.saveCustomInstructions("Always use metric units."))
        XCTAssertTrue(chat.setThinkingEnabled(true))
        XCTAssertEqual(chat.customInstructions, "Always use metric units.")
        XCTAssertTrue(chat.thinkingEnabled)

        chat.send("How far is 1000m?", model: LocalModel.catalog[0], path: path)
        try await wait(chat)

        let requests = await recorder.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertTrue(request.prompt.contains("Standing instructions from the user for every chat:\nAlways use metric units."))
        XCTAssertTrue(request.prompt.hasSuffix("<|im_start|>assistant\n<think>\n"))
        XCTAssertEqual(request.limit, 1_024 + AgentPrompt.thinkingBudgetTokens)
        XCTAssertEqual(chat.messages.last?.text, "Final concise answer.")

        let reopened = LocalChat(transcript: path, generator: recorder)
        XCTAssertEqual(reopened.customInstructions, "Always use metric units.")
        XCTAssertTrue(reopened.thinkingEnabled)
        XCTAssertTrue(reopened.saveCustomInstructions(""))
        XCTAssertEqual(reopened.customInstructions, "")
    }

    /// Recorded 2026-12-17: LFM3 1.7B thought until the cap and the chat said
    /// "invalid or unsupported tool". The step is redone once without thinking.
    func testStepThatThinksUntilTheCapIsRedoneWithoutThinking() async throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = OverThinker()
        let chat = LocalChat(transcript: path, generator: model)
        XCTAssertTrue(chat.setThinkingEnabled(true))

        chat.send("Make 14 pictures.", model: LocalModel.catalog[0], path: path)
        try await wait(chat)

        let requests = await model.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(requests[0].prompt.hasSuffix("<think>\n"))
        XCTAssertFalse(requests[1].prompt.hasSuffix("<think>\n"), "the redo runs without thinking")
        XCTAssertFalse(requests[1].prompt.contains("Call1:"), "the cut-off thought is dropped")
        XCTAssertEqual(chat.messages.last?.text, "Final concise answer.")
        XCTAssertFalse(chat.messages.contains { $0.text.contains("Call1:") })
        XCTAssertTrue(chat.thinkingEnabled, "the chat's setting is unchanged")
    }

    /// A thought past its budget is closed and the model answers from there.
    func testThoughtPastItsBudgetIsClosedAndTheModelGoesOn() async throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = EndlessThinker()
        let chat = LocalChat(transcript: path, generator: model)
        XCTAssertTrue(chat.setThinkingEnabled(true))

        chat.send("Make 14 pictures.", model: LocalModel.catalog[0], path: path)
        for _ in 0..<1_000 {
            if !chat.running { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(chat.running)

        let requests = await model.requests
        XCTAssertEqual(requests.count, 2)
        let first = try XCTUnwrap(requests.first), second = try XCTUnwrap(requests.last)
        XCTAssertTrue(first.prompt.hasSuffix("<think>\n"))
        XCTAssertTrue(second.prompt.hasPrefix(first.prompt), "the second pass goes on from the first")
        // Where the cut falls, worked out with the same budget.
        var budget = ThinkingBudget(tokens: AgentPrompt.thinkingBudgetTokens)
        var thought = "", cut = 0
        while true {
            let piece = " w\(cut)"
            thought += piece
            if budget.feed(piece, output: thought) { break }
            cut += 1
        }
        XCTAssertEqual(second.prompt, first.prompt + ThinkingBudget.closing(thought))
        XCTAssertEqual(second.limit, first.limit - budget.estimatedTokens)
        let pieces = await model.firstPassPieces
        XCTAssertLessThan(pieces, first.limit, "the first pass was stopped")
        XCTAssertEqual(chat.messages.last?.text, "Final concise answer.")
    }
}
