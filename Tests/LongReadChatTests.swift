import XCTest
@testable import KeelMobile

@MainActor
final class LongReadChatTests: XCTestCase {
    /// Writes a note per section, then the answer. Can stall at a section until stopped.
    private actor Model: LocalGenerating {
        var prompts: [String] = []
        private var stallAt: Int?
        init(stallAt: Int? = nil) { self.stallAt = stallAt }
        func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                      onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
            prompts.append(request.prompt)
            if prompts.count == stallAt {
                while !cancellation.isCancelled { try await Task.sleep(nanoseconds: 5_000_000) }
                throw CancellationError()
            }
            onText(request.prompt.contains(LongRead.system) ? "- note \(prompts.count)" : "The whole meeting was about the roof.")
            return 8
        }
    }

    private let model = LocalModel.catalog[0]

    private func transcript() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("keel-long-read-\(UUID().uuidString)/chat.json")
    }

    private func meeting() -> Attachment {
        let text = (0..<60).map { "[\($0):00] Minute \($0): " + String(repeating: "the roof and the budget. ", count: 30) }.joined(separator: "\n")
        return Attachment(filename: "Meeting transcript.txt", mimeType: "text/plain", extractedText: text, byteSize: text.utf8.count, source: .audio)
    }

    private func wait(_ what: String, _ done: () async -> Bool) async throws {
        for _ in 0..<500 {
            if await done() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out: \(what)")
    }

    func testASummaryReadsEverySectionAndALaterQuestionReusesTheNotes() async throws {
        let path = transcript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let generator = Model()
        let chat = LocalChat(transcript: path, generator: generator)
        let file = meeting()
        let count = LongRead.sections(file.extractedText, limit: LongRead.sectionCharacters(contextSize: chat.effectiveContextSize(for: model))).count
        XCTAssertGreaterThan(count, 1)
        XCTAssertTrue(chat.send(Transcript.summaryPrompt, attachments: [file], model: model, path: path))
        try await wait("the summary") { !chat.running }

        XCTAssertNil(chat.error)
        var prompts = await generator.prompts
        XCTAssertEqual(prompts.count, count + 1)
        XCTAssertTrue(prompts.dropLast().last?.contains("Minute 59:") == true, "The end is read")
        let answer = try XCTUnwrap(prompts.last)
        XCTAssertTrue(answer.contains("- note 1"))
        XCTAssertTrue(answer.contains("- note \(count)"))
        XCTAssertFalse(answer.contains("Attachment truncated"))
        XCTAssertEqual(chat.messages.map(\.role), ["user", "assistant"])
        XCTAssertTrue(chat.messages.last?.text.contains("roof") == true)

        XCTAssertTrue(chat.send("Now summarize it in one sentence", model: model, path: path))
        try await wait("the second answer") { !chat.running }
        prompts = await generator.prompts
        XCTAssertEqual(prompts.count, count + 2, "Notes are not taken twice")
    }

    func testAnotherQuestionDoesNotReadTheWholeFile() async throws {
        let path = transcript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let generator = Model()
        let chat = LocalChat(transcript: path, generator: generator)
        XCTAssertTrue(chat.send("Who opened the call?", attachments: [meeting()], model: model, path: path))
        try await wait("the answer") { !chat.running }
        let prompts = await generator.prompts
        XCTAssertEqual(prompts.count, 1)
    }

    func testAStoppedReadGoesOnFromTheNextSection() async throws {
        let path = transcript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let generator = Model(stallAt: 2)
        let chat = LocalChat(transcript: path, generator: generator)
        let file = meeting()
        let count = LongRead.sections(file.extractedText, limit: LongRead.sectionCharacters(contextSize: chat.effectiveContextSize(for: model))).count
        XCTAssertTrue(chat.send("Summarize", attachments: [file], model: model, path: path))
        try await wait("the second section") { await generator.prompts.count == 2 }
        chat.stop()
        try await wait("the stop") { !chat.running }
        XCTAssertEqual(chat.messages.first?.attachments?.first?.notes?.taken, ["- note 1"])
        XCTAssertTrue(chat.canContinueReply)

        chat.continueReply(model: model, path: path)
        try await wait("the answer") { !chat.running }
        let prompts = await generator.prompts
        // The first section once, the stopped one twice, the rest once, then the answer.
        XCTAssertEqual(prompts.count, count + 2)
        XCTAssertEqual(chat.messages.first?.attachments?.first?.notes?.isComplete, true)
    }
}
