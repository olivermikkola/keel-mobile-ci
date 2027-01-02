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
                    try await Task.sleep(nanoseconds: 100_000)
                }
                return request.limit
            }
            onText("Final concise answer.")
            return 4
        }
    }

    /// Repeats a phrase inside `<think>` until stopped, then answers cleanly after `</think>`.
    private actor LoopingThinker: LocalGenerating {
        var requests: [LocalGenerationRequest] = []
        func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                      onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
            requests.append(request)
            if requests.count == 1 {
                for _ in 0..<400 {
                    if cancellation.isCancelled { return 40 }
                    onText("check step one again ")
                    try await Task.sleep(nanoseconds: 500_000)
                }
                return 400
            }
            onText("42")
            return 1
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

        let model = LocalModel.catalog[0] // 16K context
        chat.send("How far is 1000m?", model: model, path: path)
        try await wait(chat)

        let requests = await recorder.requests
        let request = try XCTUnwrap(requests.first)
        let expectedBudget = StepBudget(modeReplyTokens: AgentPrompt.writingReplyTokens,
                                        smallModel: StepBudget.isSmallModel(bytes: model.bytes),
                                        thinking: true,
                                        contextTokens: Int(chat.effectiveContextSize(for: model)))
        XCTAssertTrue(request.prompt.contains("Standing instructions from the user for every chat:\nAlways use metric units."))
        XCTAssertTrue(request.prompt.hasSuffix("<|im_start|>assistant\n<think>\n"))
        XCTAssertEqual(request.limit, expectedBudget.replyLimit)
        XCTAssertEqual(chat.messages.last?.text, "Final concise answer.")
        XCTAssertEqual(chat.messages.last?.thought, "Reasoning step first.")

        let reopened = LocalChat(transcript: path, generator: recorder)
        XCTAssertEqual(reopened.customInstructions, "Always use metric units.")
        XCTAssertTrue(reopened.thinkingEnabled)
        XCTAssertEqual(reopened.messages.last?.thought, "Reasoning step first.")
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

    /// A thought past its dedicated budget is closed and the model gets its full answer budget.
    func testThoughtPastItsBudgetIsClosedAndTheModelGoesOn() async throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = EndlessThinker()
        let chat = LocalChat(transcript: path, generator: model)
        XCTAssertTrue(chat.setThinkingEnabled(true))
        // Use 4K starter model so the test runs fast while verifying exact context-scaled thinkingLimit.
        let starter = LocalModel.qwen3Starter
        let expectedStep = StepBudget(modeReplyTokens: AgentPrompt.writingReplyTokens,
                                      smallModel: StepBudget.isSmallModel(bytes: starter.bytes),
                                      thinking: true,
                                      contextTokens: Int(chat.effectiveContextSize(for: starter)))

        chat.send("Make 14 pictures.", model: starter, path: path)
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
        // Where the cut falls, worked out with the same dedicated thinking budget.
        var budget = ThinkingBudget(tokens: expectedStep.thinkingLimit)
        var thought = "", cut = 0
        while true {
            let piece = " w\(cut)"
            thought += piece
            if budget.feed(piece, output: thought) { break }
            cut += 1
        }
        XCTAssertEqual(second.prompt, first.prompt + ThinkingBudget.closing(thought))
        XCTAssertEqual(second.limit, expectedStep.answerLimit, "Answer gets its full dedicated budget")
        let pieces = await model.firstPassPieces
        XCTAssertLessThan(pieces, first.limit, "the first pass was stopped")
        XCTAssertEqual(chat.messages.last?.text, "Final concise answer.")
        XCTAssertEqual(chat.messages.last?.thought, thought.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A repetition loop inside `<think>` closes the thought instead of leaking raw thought text.
    func testLoopInsideThoughtClosesThoughtAndAnswersCleanly() async throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = LoopingThinker()
        let chat = LocalChat(transcript: path, generator: model)
        XCTAssertTrue(chat.setThinkingEnabled(true))

        chat.send("Solve the puzzle.", model: LocalModel.catalog[0], path: path)
        for _ in 0..<1_000 where chat.running { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(chat.running)

        let requests = await model.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(requests[1].prompt.contains("</think>\n\n"))
        XCTAssertEqual(chat.messages.last?.text, "42")
        XCTAssertFalse(chat.messages.last?.note?.contains("repeating itself") == true)
    }

    func testReplyLanguagePersistsAndRendersIntoPrompt() async throws {
        let path = tempTranscript()
        let savedDefault = UserDefaults.standard.object(forKey: ReplyLanguage.storageKey)
        defer {
            try? FileManager.default.removeItem(at: path.deletingLastPathComponent())
            if let savedDefault {
                UserDefaults.standard.set(savedDefault, forKey: ReplyLanguage.storageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: ReplyLanguage.storageKey)
            }
        }
        UserDefaults.standard.removeObject(forKey: ReplyLanguage.storageKey)

        let recorder = Recorder(reply: "Hallo!")
        let chat = LocalChat(transcript: path, generator: recorder)
        XCTAssertEqual(chat.replyLanguage, ReplyLanguage.matchMessage)

        chat.send("Hello", model: LocalModel.catalog[0], path: path)
        try await wait(chat)
        let firstRequests = await recorder.requests
        let firstPrompt = try XCTUnwrap(firstRequests.first?.prompt)
        XCTAssertTrue(firstPrompt.contains("Reply in the same language as the user's message."))

        chat.replyLanguage = "de"
        let reopened = LocalChat(transcript: path, generator: recorder)
        XCTAssertEqual(reopened.replyLanguage, "de")
        reopened.send("Hello", model: LocalModel.catalog[0], path: path)
        try await wait(reopened)
        let allRequests = await recorder.requests
        let secondPrompt = try XCTUnwrap(allRequests.last?.prompt)
        XCTAssertTrue(secondPrompt.contains("Always reply in German."))
    }
}
