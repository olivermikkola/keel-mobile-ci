import XCTest
@testable import KeelMobile

@MainActor
final class AppleModelChatTests: XCTestCase {
    func testDeclinedReplyCannotBeContinuedWithAnotherModel() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("chat.json")
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }

        let model = RefusingModel()
        let chat = LocalChat(transcript: path, generator: model)
        chat.send("A sample request", model: .apple, path: path)
        // The run's first test: a slow Mac can need 25 s while the simulator starts.
        for _ in 0..<6000 where chat.running {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertFalse(chat.running)
        XCTAssertEqual(chat.error, "Try asking a different question.")
        XCTAssertEqual(chat.messages.map(\.role), ["user", "assistant"])
        XCTAssertTrue(chat.messages.last?.text.contains("declined this request") == true)
        XCTAssertFalse(chat.canContinueReply)
        chat.continueReply(model: .qwen3Starter, path: path)
        XCTAssertFalse(chat.running)
        let calls = await model.calls
        XCTAssertEqual(calls, 1)

        let reopened = LocalChat(transcript: path, generator: model)
        XCTAssertFalse(reopened.canContinueReply)
        XCTAssertEqual(reopened.messages.last?.text, chat.messages.last?.text)
    }
}

private actor RefusingModel: LocalGenerating {
    private(set) var calls = 0

    func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                  onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
        calls += 1
        throw AppleModelRunner.Failure(kind: .guardrailViolation, detail: "Sample refusal.")
    }
}
