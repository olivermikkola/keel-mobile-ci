import XCTest
@testable import KeelMobile

@MainActor
final class ReplyContinuationTests: XCTestCase {
    private actor ScriptedCapModel: LocalGenerating {
        struct Turn {
            let text: String
            let hitsLimit: Bool
            let hangBeforeText: Bool
            init(_ text: String, hitsLimit: Bool = false, hangBeforeText: Bool = false) {
                self.text = text
                self.hitsLimit = hitsLimit
                self.hangBeforeText = hangBeforeText
            }
        }

        var turns: [Turn]
        var requests: [LocalGenerationRequest] = []

        init(_ turns: [Turn]) { self.turns = turns }

        func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                      onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
            requests.append(request)
            let turn = turns.isEmpty ? Turn("Done.") : turns.removeFirst()
            if turn.hangBeforeText {
                onPrefill(10, 100)
                while !cancellation.isCancelled {
                    try await Task.sleep(nanoseconds: 5_000_000)
                }
                throw CancellationError()
            }
            if !turn.text.isEmpty {
                onText(turn.text)
            }
            return turn.hitsLimit ? request.limit : max(1, turn.text.count / 4)
        }
    }

    private func tempTranscript() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("keel-continue-tests-\(UUID().uuidString)")
            .appendingPathComponent("chat.json")
    }

    private func settle(_ chat: LocalChat) async throws {
        for _ in 0..<600 where chat.running {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(chat.running)
    }

    private var lfm3: LocalModel {
        LocalModel.catalog.first { $0.id == "lfm3" } ?? LocalModel.catalog[0]
    }

    /// Reproduces the 2027-01-01 recording: LFM3 1.7B with Thinking on hits
    /// `reply limit reached`, offers Continue, and resumes via exact assistant-prefix
    /// continuation (preserving `<think>...</think>` for KV-cache reuse and adding no
    /// synthetic "Continue" user bubble).
    func testReplyLimitReachedWithThinkingContinuesViaExactAssistantPrefix() async throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let firstRaw = "Step 1: 2027 in base 7 is 5624.\n</think>\n\nThus A = 2. Sim"
        let secondChunk = "ilarly, the last non-zero digit of 25! is 4."
        let model = ScriptedCapModel([
            .init(firstRaw, hitsLimit: true),
            .init(secondChunk, hitsLimit: false),
        ])
        let chat = LocalChat(transcript: path, generator: model)
        XCTAssertTrue(chat.setThinkingEnabled(true))
        chat.contextWindowCap = .k16
        defer { chat.contextWindowCap = .auto }

        chat.send("Solve the four-step challenge.", model: lfm3, path: path)
        try await settle(chat)

        XCTAssertNil(chat.error)
        XCTAssertTrue(chat.canContinueReply)
        XCTAssertFalse(chat.lastReplyFinished)
        XCTAssertEqual(chat.continueReplyBannerText, "Reply reached its length limit.")
        let cutMessage = try XCTUnwrap(chat.messages.last)
        XCTAssertEqual(cutMessage.text, "Thus A = 2. Sim")
        XCTAssertEqual(cutMessage.thought, "Step 1: 2027 in base 7 is 5624.")
        XCTAssertEqual(cutMessage.resume?.includesThinking, true)
        XCTAssertTrue(cutMessage.note?.contains("reply limit reached") == true, cutMessage.note ?? "")

        // Tap Continue: exact prefix reuse, fresh answer limit, single merged reply.
        chat.continueReply(model: lfm3, path: path)
        try await settle(chat)

        let requests = await model.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[1].prompt, requests[0].prompt + firstRaw)
        XCTAssertTrue(requests[1].keepCheckpoint, "Continuing preserves the earlier turn's checkpoint")
        let expectedBudget = StepBudget(modeReplyTokens: AgentPrompt.writingReplyTokens,
                                        smallModel: StepBudget.isSmallModel(bytes: lfm3.bytes),
                                        thinking: true,
                                        contextTokens: Int(chat.effectiveContextSize(for: lfm3)))
        XCTAssertEqual(requests[0].limit, expectedBudget.replyLimit)
        XCTAssertEqual(requests[1].limit, expectedBudget.answerLimit)

        XCTAssertFalse(chat.canContinueReply)
        XCTAssertTrue(chat.lastReplyFinished)
        XCTAssertEqual(chat.messages.filter { $0.role == "user" }.map(\.text), ["Solve the four-step challenge."])
        XCTAssertEqual(chat.messages.last?.text, "Thus A = 2. Similarly, the last non-zero digit of 25! is 4.")
        XCTAssertEqual(chat.messages.last?.thought, "Step 1: 2027 in base 7 is 5624.")
        XCTAssertNil(chat.messages.last?.resume)
    }

    /// Typing "Continue" (or Finnish "Jatka") after a cut reply routes to true
    /// assistant-prefix continuation instead of appending a user message.
    func testTypedContinueAndFinnishJatkaUseAssistantPrefixContinuation() async throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = ScriptedCapModel([
            .init("Part 1 of the proof, ending mid-", hitsLimit: true),
            .init("sentence and continuing to Part 2, ending ", hitsLimit: true),
            .init("cleanly at QED.", hitsLimit: false),
        ])
        let chat = LocalChat(transcript: path, generator: model)

        chat.send("Prove the theorem.", model: lfm3, path: path)
        try await settle(chat)
        XCTAssertTrue(chat.canContinueReply)

        XCTAssertTrue(chat.send("Continue", model: lfm3, path: path))
        try await settle(chat)
        XCTAssertTrue(chat.canContinueReply)

        XCTAssertTrue(chat.send("Jatka.", model: lfm3, path: path))
        try await settle(chat)

        let requests = await model.requests
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(requests[1].prompt, requests[0].prompt + "Part 1 of the proof, ending mid-")
        XCTAssertEqual(requests[2].prompt, requests[0].prompt + "Part 1 of the proof, ending mid-sentence and continuing to Part 2, ending ")
        XCTAssertEqual(chat.messages.filter { $0.role == "user" }.map(\.text), ["Prove the theorem."])
        XCTAssertEqual(chat.messages.last?.text, "Part 1 of the proof, ending mid-sentence and continuing to Part 2, ending cleanly at QED.")
        XCTAssertFalse(chat.canContinueReply)
    }

    /// A reply stopped while still inside `<think>` preserves the open thought and
    /// continues inside `<think>` on Continue.
    func testStoppedMidThoughtResumesInsideThinkingAndFinishesAnswer() async throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = PauseDuringThoughtModel()
        let chat = LocalChat(transcript: path, generator: model)
        XCTAssertTrue(chat.setThinkingEnabled(true))

        chat.send("Compute 25! trailing zeros.", model: lfm3, path: path)
        for _ in 0..<400 {
            if await model.emittedThought { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        chat.stop()
        try await settle(chat)

        XCTAssertTrue(chat.canContinueReply)
        XCTAssertEqual(chat.messages.last?.text, "")
        XCTAssertEqual(chat.messages.last?.resume?.isOpenThought, true)

        chat.continueReply(model: lfm3, path: path)
        try await settle(chat)

        let requests = await model.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[1].prompt, requests[0].prompt + "Count factors of 5: 25/5 = 5")
        XCTAssertEqual(chat.messages.last?.text, "There are 6 trailing zeros.")
        XCTAssertEqual(chat.messages.last?.thought, "Count factors of 5: 25/5 = 5, plus 25/25 = 1, total 6.")
    }

    /// Legacy saved chats that hit `reply limit reached` before `resume` was stored
    /// still continue via assistant-prefix continuation rather than a fake user turn.
    func testLegacyReplyLimitReachedMessageContinuesWithoutFakeUserTurn() async throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let saved = SavedTasks(task: SavedTask(messages: [
            ChatMessage(role: "user", text: "Explain Lucas theorem."),
            ChatMessage(role: "assistant", text: "Lucas theorem states that", note: "LFM3 · 1.7B · 46.9s · reply limit reached"),
        ]))
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(saved).write(to: path)

        let model = ScriptedCapModel([.init(" C(n, k) mod p equals the product of digit binomials.", hitsLimit: false)])
        let chat = LocalChat(transcript: path, generator: model)
        XCTAssertTrue(chat.canContinueReply)
        XCTAssertEqual(chat.continueReplyBannerText, "Reply reached its length limit.")

        chat.continueReply(model: lfm3, path: path)
        try await settle(chat)

        let requests = await model.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertTrue(requests[0].prompt.hasSuffix("<|im_start|>assistant\n<think></think>Lucas theorem states that"), requests[0].prompt)
        XCTAssertEqual(chat.messages.filter { $0.role == "user" }.map(\.text), ["Explain Lucas theorem."])
        XCTAssertEqual(chat.messages.last?.text, "Lucas theorem states that C(n, k) mod p equals the product of digit binomials.")
    }

    /// Stopping during Continue's prefill keeps the existing partial text intact.
    func testStoppingDuringContinuePrefillPreservesExistingPartialText() async throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = ScriptedCapModel([
            .init("Already written part.", hitsLimit: true),
            .init("", hitsLimit: false, hangBeforeText: true),
        ])
        let chat = LocalChat(transcript: path, generator: model)
        chat.send("Write a summary.", model: lfm3, path: path)
        try await settle(chat)
        XCTAssertTrue(chat.canContinueReply)

        chat.continueReply(model: lfm3, path: path)
        for _ in 0..<200 {
            if await model.requests.count == 2 { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        // Existing partial text remains visible immediately while continuing.
        XCTAssertEqual(chat.messages.last?.text, "Already written part.")
        chat.stop()
        try await settle(chat)

        XCTAssertEqual(chat.messages.last?.text, "Already written part.")
        XCTAssertTrue(chat.canContinueReply)
        XCTAssertEqual(chat.messages.last?.resume?.text, "Already written part.")
    }
}

private actor PauseDuringThoughtModel: LocalGenerating {
    var requests: [LocalGenerationRequest] = []
    var emittedThought = false

    func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                  onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
        requests.append(request)
        if requests.count == 1 {
            onText("Count factors of 5: 25/5 = 5")
            emittedThought = true
            while !cancellation.isCancelled {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            throw CancellationError()
        }
        onText(", plus 25/25 = 1, total 6.\n</think>\n\nThere are 6 trailing zeros.")
        return 16
    }
}
