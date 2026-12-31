import XCTest
@testable import KeelMobile

/// A question sent before any model is ready stays in the chat and is
/// answered once one is.
@MainActor
final class WaitingQuestionTests: XCTestCase {
    private actor Answering: LocalGenerating {
        private(set) var prompts: [String] = []
        func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                      onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
            prompts.append(request.prompt)
            onText("Leaves lose their green.")
            return 5
        }
    }

    private func transcript() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("chat.json")
    }

    private func finish(_ chat: LocalChat) async throws {
        for _ in 0..<500 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(chat.running)
    }

    func testAQuestionWaitsSurvivesARelaunchAndIsAnsweredOnce() async throws {
        let path = transcript(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = LocalModel.catalog[0], generator = Answering()
        let first = LocalChat(transcript: path, generator: generator)
        XCTAssertTrue(first.send("Why do leaves change colour?", attachments: [], model: model, path: path, ready: false))
        XCTAssertFalse(first.running, "Nothing runs without a model")
        XCTAssertTrue(first.waitingForModel)
        XCTAssertFalse(first.send("And another", attachments: [], model: model, path: path, ready: false))
        XCTAssertFalse(first.send("2+2", attachments: [], model: model, path: path))
        XCTAssertEqual(first.messages.map(\.text), ["Why do leaves change colour?"])
        let early = await generator.prompts
        XCTAssertTrue(early.isEmpty)

        let reopened = LocalChat(transcript: path, generator: generator)
        XCTAssertTrue(reopened.waitingForModel)
        XCTAssertTrue(reopened.answerWaiting(model: model, path: path))
        XCTAssertFalse(reopened.waitingForModel)
        try await finish(reopened)
        XCTAssertEqual(reopened.messages.map(\.role), ["user", "assistant"])
        XCTAssertEqual(reopened.messages.last?.text, "Leaves lose their green.")
        XCTAssertTrue(reopened.lastReplyFinished)
        XCTAssertFalse(reopened.answerWaiting(model: model, path: path), "Answered once")
        let prompts = await generator.prompts
        XCTAssertTrue(prompts.first?.contains("Why do leaves change colour?") == true)
    }

    func testAnOrdinaryUnansweredMessageIsNotTreatedAsWaiting() async throws {
        let path = transcript(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let chat = LocalChat(transcript: path, generator: Answering())
        XCTAssertFalse(chat.waitingForModel)
        XCTAssertFalse(chat.lastReplyFinished)
        XCTAssertFalse(chat.answerWaiting(model: LocalModel.catalog[0], path: path))
    }

    func testArithmeticIsStillAnsweredWithoutAModel() {
        let path = transcript(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let chat = LocalChat(transcript: path, generator: Answering())
        XCTAssertTrue(chat.send("What is 17 × 23?", attachments: [], model: LocalModel.catalog[0], path: path, ready: false))
        XCTAssertFalse(chat.waitingForModel)
        XCTAssertEqual(chat.messages.last?.text, "391")
    }
}
