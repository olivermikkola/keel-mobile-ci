import XCTest
@testable import KeelMobile

@MainActor
final class EditAndRetryTests: XCTestCase {
    private actor Scripted: LocalGenerating {
        private var replies: [String]
        private(set) var prompts: [String] = []
        init(_ replies: [String]) { self.replies = replies }
        func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                      onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
            prompts.append(request.prompt)
            onText(replies.isEmpty ? "Done." : replies.removeFirst())
            return 5
        }
    }

    private let model = LocalModel.catalog[0]

    private func transcript() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("chat.json")
    }

    private func finish(_ chat: LocalChat) async throws {
        for _ in 0..<500 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(chat.running)
        XCTAssertNil(chat.error)
    }

    func testTryAgainReplacesOnlyTheLatestReply() async throws {
        let path = transcript(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let generator = Scripted(["Hello.", "A weak answer.", "A better answer."])
        let chat = LocalChat(transcript: path, generator: generator)
        XCTAssertNil(chat.retryableReplyID)
        chat.send("Say hello", model: model, path: path); try await finish(chat)
        chat.send("Why is the sky blue?", model: model, path: path); try await finish(chat)
        XCTAssertEqual(chat.retryableReplyID, chat.messages.last?.id)
        XCTAssertFalse(chat.redoDropsResults)
        XCTAssertTrue(chat.retryReply(model: model, path: path)); try await finish(chat)
        XCTAssertEqual(chat.messages.map(\.text), ["Say hello", "Hello.", "Why is the sky blue?", "A better answer."])
        let last = await generator.prompts.last
        XCTAssertEqual(last?.contains("A weak answer."), false, "The model does not see the dropped reply")
        XCTAssertEqual(LocalChat(transcript: path, generator: generator).messages.last?.text, "A better answer.")
    }

    func testEditingReplacesTheMessageAndItsReply() async throws {
        let path = transcript(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let generator = Scripted(["Turku is a city.", "Tampere is a city."])
        let chat = LocalChat(transcript: path, generator: generator)
        chat.send("Tell me about Turku", model: model, path: path); try await finish(chat)
        let id = try XCTUnwrap(chat.editableMessageID)
        XCTAssertFalse(chat.resend(id, text: "  ", attachments: [], model: model, path: path), "Nothing to send")
        XCTAssertEqual(chat.messages.map(\.text), ["Tell me about Turku", "Turku is a city."], "A refused edit changes nothing")
        XCTAssertTrue(chat.resend(id, text: "Tell me about Tampere", attachments: [], model: model, path: path))
        try await finish(chat)
        XCTAssertEqual(chat.messages.map(\.text), ["Tell me about Tampere", "Tampere is a city."])
        let last = await generator.prompts.last
        XCTAssertEqual(last?.contains("Turku"), false)
        XCTAssertFalse(chat.resend(id, text: "Again", attachments: [], model: model, path: path), "The old message is gone")
    }

    func testAnswersMadeWithoutAModelCanBeEditedButNotTriedAgain() async throws {
        let path = transcript(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let chat = LocalChat(transcript: path, generator: Scripted([]))
        chat.send("What is 17 × 23?", model: model, path: path)
        XCTAssertNil(chat.retryableReplyID)
        XCTAssertFalse(chat.retryReply(model: model, path: path))
        let id = try XCTUnwrap(chat.editableMessageID)
        XCTAssertTrue(chat.resend(id, text: "What is 17 × 24?", attachments: [], model: model, path: path))
        XCTAssertEqual(chat.messages.map(\.text), ["What is 17 × 24?", "408"])
    }

    func testAReplyWhoseFileWasSavedCannotBeUndoneByAccident() async throws {
        let path = transcript(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let create = "<tool_call>\n<function=create_file>\n<parameter=path>\nnotes.md\n</parameter>\n<parameter=new_text>\n# Notes\n\nMilk\n</parameter>\n</function>\n</tool_call>"
        let chat = LocalChat(transcript: path, generator: Scripted([create, "I wrote notes.md."]))
        chat.send("Create a file notes.md with a shopping list", model: model, path: path); try await finish(chat)
        let edit = try XCTUnwrap(chat.fileEdits.first, "\(chat.messages.map(\.text))")
        XCTAssertEqual(edit.decision, .pending)
        XCTAssertNotNil(chat.retryableReplyID)
        XCTAssertTrue(chat.redoDropsResults, "The screen asks before dropping an unsaved file")
        chat.applyEdit(edit.id)
        for _ in 0..<500 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(chat.fileEdits.first?.decision, .applied)
        XCTAssertNil(chat.retryableReplyID)
        XCTAssertNil(chat.editableMessageID)
    }
}
