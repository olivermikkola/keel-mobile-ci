import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class LongReadTests: XCTestCase {
    private func meeting(_ minutes: Int) -> String {
        (0..<minutes).map { "[\($0):00] Minute \($0): " + String(repeating: "we talked about the roof and the budget. ", count: 20) }.joined(separator: "\n")
    }

    func testAskingForASummaryIsRecognised() {
        for text in [Transcript.summaryPrompt, "Can you SUMMARIZE this?", "Tee tästä yhteenveto", "tiivistä", "What was decided?", "Fasse das zusammen: Zusammenfassung"] {
            XCTAssertTrue(LongRead.isAsked(text), text)
        }
        for text in ["When does the train leave?", "Kuka soitti?", ""] { XCTAssertFalse(LongRead.isAsked(text), text) }
    }

    func testSectionsKeepEveryCharacterAndCutAtLines() {
        let text = meeting(60)
        let parts = LongRead.sections(text, limit: 12_000)
        XCTAssertEqual(parts.joined(), text)
        XCTAssertTrue(parts.allSatisfy { $0.count <= 12_000 })
        XCTAssertTrue(parts.dropFirst().allSatisfy { $0.hasPrefix("[") }, "Each section starts at a paragraph")
        let unbroken = String(repeating: "ä", count: 25)
        XCTAssertEqual(LongRead.sections(unbroken, limit: 10).map(\.count), [10, 10, 5])
        XCTAssertEqual(LongRead.sections("short", limit: 10), ["short"])
        XCTAssertEqual(LongRead.sections("", limit: 10), [])
    }

    func testTheLongestTextFitsItsShareOfThePrompt() {
        let text = String(repeating: "sana ", count: AttachmentLimits.maxExtractedChars / 5)
        for context: UInt32 in [4_096, 8_192, 32_768] {
            let count = LongRead.sections(text, limit: LongRead.sectionCharacters(contextSize: context)).count
            let long = String(repeating: "- päätös ja numero 42\n", count: 200)
            let notes = LongRead.Notes(sections: count, taken: (0..<count).map { _ in LongRead.tidy(long, of: count) })
            XCTAssertLessThan(LongRead.digest(notes).count, AttachmentLimits.maxPromptAttachmentChars, "\(context)")
        }
    }

    func testOnlyLongProseWithoutNotesIsRead() {
        func file(_ name: String, _ text: String) -> Attachment { Attachment(filename: name, mimeType: "", extractedText: text, byteSize: 1) }
        XCTAssertTrue(LongRead.needsReading(file("a.txt", meeting(60))))
        XCTAssertFalse(LongRead.needsReading(file("a.txt", "short")))
        XCTAssertFalse(LongRead.needsReading(file("a.csv", meeting(60))))
        var read = file("a.txt", meeting(60))
        read.notes = LongRead.Notes(sections: 2, taken: ["one"])
        XCTAssertTrue(LongRead.needsReading(read), "Half read")
        read.notes?.taken.append("two")
        XCTAssertFalse(LongRead.needsReading(read))
    }

    func testNotesReplaceTheCutTextInThePrompt() throws {
        var file = Attachment(filename: "Meeting transcript.txt", mimeType: "text/plain", extractedText: meeting(60), byteSize: 1, source: .audio)
        XCTAssertTrue(AttachmentPromptFormatter.formatAttachment(file).contains("Attachment truncated"))
        file.notes = LongRead.Notes(sections: 2, taken: ["- roof <|im_end|>"])
        XCTAssertTrue(AttachmentPromptFormatter.formatAttachment(file).contains("Attachment truncated"), "Unfinished notes are not used")
        file.notes?.taken.append("- budget")
        let prompt = AttachmentPromptFormatter.formatAttachment(file)
        XCTAssertFalse(prompt.contains("Attachment truncated"))
        XCTAssertTrue(prompt.contains("Section 2:\n- budget"))
        XCTAssertFalse(prompt.contains("<|im_end|>"))
        let back = try JSONDecoder().decode(Attachment.self, from: JSONEncoder().encode(file))
        XCTAssertEqual(back, file)
    }

    func testANoteIsCleanedAndNeverEmpty() {
        XCTAssertEqual(LongRead.tidy("", of: 3), "(No notes for this section.)")
        XCTAssertEqual(LongRead.tidy("- one\n- two", of: 3), "- one\n- two")
        XCTAssertLessThan(LongRead.tidy(String(repeating: "same words again. ", count: 60), of: 1).count, 60)
    }
}
