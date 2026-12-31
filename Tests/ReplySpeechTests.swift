import XCTest
import AVFoundation
import SwiftUI
@testable import KeelMobile

@MainActor
final class ReplySpeechTests: XCTestCase {
    func testSpeakToggleAndCompletionReleaseSessionAndIgnoreStaleCallback() {
        var finishCallback: ReplySpeech.Finish?
        var spokenInputs: [String] = []
        var stops = 0
        let speech = ReplySpeech { text, finish in
            spokenInputs.append(text)
            finishCallback = finish
            return { stops += 1 }
        }
        let firstID = UUID()
        speech.toggle(messageID: firstID, text: "Hello **world**.\n\n```swift\nlet x = 1\n```\n\nDone.")
        XCTAssertEqual(speech.speakingMessageID, firstID)
        XCTAssertEqual(spokenInputs, ["Hello world.\n\nDone."])

        // Toggling the same message stops playback.
        speech.toggle(messageID: firstID, text: "Ignored")
        XCTAssertNil(speech.speakingMessageID)
        XCTAssertEqual(stops, 1)

        // Stale finish callback from the stopped utterance does nothing.
        let staleFinish = finishCallback
        let secondID = UUID()
        speech.speak(messageID: secondID, text: "Second reply")
        XCTAssertEqual(speech.speakingMessageID, secondID)
        staleFinish?()
        XCTAssertEqual(speech.speakingMessageID, secondID)
        XCTAssertEqual(stops, 1)

        // Current finish callback clears the speaking state cleanly.
        finishCallback?()
        XCTAssertNil(speech.speakingMessageID)
        XCTAssertEqual(stops, 2)
    }

    func testSceneInactivityStopsSpeakingImmediately() {
        var stops = 0
        let speech = ReplySpeech { _, _ in
            return { stops += 1 }
        }
        let id = UUID()
        speech.speak(messageID: id, text: "Read this aloud")
        XCTAssertEqual(speech.speakingMessageID, id)
        XCTAssertFalse(speech.sceneDidChange(.active))
        XCTAssertTrue(speech.sceneDidChange(.inactive))
        XCTAssertNil(speech.speakingMessageID)
        XCTAssertEqual(stops, 1)
    }

    func testEmptyOrToolOnlyReplyDoesNotStartSynthesizer() {
        var starts = 0
        let speech = ReplySpeech { _, _ in
            starts += 1
            return {}
        }
        speech.speak(messageID: UUID(), text: "<tool_call>\n<function=list_files>\n<parameter=path>.</parameter>\n</function>\n</tool_call>")
        XCTAssertNil(speech.speakingMessageID)
        XCTAssertEqual(starts, 0)
    }

    func testSystemSpeechUtteranceCapsLengthAndUsesDefaultRate() {
        let long = String(repeating: "b", count: SpeechText.maxCharacters + 200)
        let utterance = SystemSpeechOutput.makeUtterance(long, locale: Locale(identifier: "en-US"))
        XCTAssertEqual(utterance.speechString.count, SpeechText.maxCharacters)
        XCTAssertEqual(utterance.rate, AVSpeechUtteranceDefaultSpeechRate)
    }

    func testFinnishReplyOnAnEnglishPhoneGetsAFinnishVoice() throws {
        let finnish = "Huomenna sataa aamulla, mutta iltapäivällä aurinko paistaa ja voit lähteä pyöräilemään."
        XCTAssertEqual(ReplyVoice.language(of: finnish), "fi")
        try XCTSkipUnless(AVSpeechSynthesisVoice.speechVoices().contains { $0.language.hasPrefix("fi") }, "no Finnish voice in this simulator")
        let utterance = SystemSpeechOutput.makeUtterance(finnish, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(utterance.voice?.language.hasPrefix("fi"), true)
    }

    func testKokoroReadsOnlyEnglishAndOnlyWhenItFits() {
        let english = "The ferry leaves at eight in the morning, so we should pack tonight."
        func voice(_ text: String, chosen: String = "af_heart", installed: Bool = true, free: Int = 2_000_000_000) -> String? {
            ReplyVoice.kokoroVoice(for: text, chosen: chosen, offered: ["af_heart"], installed: installed, freeBytes: free)
        }
        XCTAssertEqual(voice(english), "af_heart")
        XCTAssertNil(voice("Lautta lähtee aamulla kahdeksalta, joten pakataan tavarat jo tänä iltana."))
        XCTAssertNil(voice(english, chosen: ""))
        XCTAssertNil(voice(english, chosen: "removed"))
        XCTAssertNil(voice(english, installed: false))
        XCTAssertNil(voice(english, free: 500_000_000))
    }

    /// Stands in for Kokoro: writes a short real audio file per piece.
    private actor StandInVoice: NarrationSpeaking {
        private(set) var spoken: [String] = []
        private(set) var unloads = 0
        func speak(_ text: String, voice: String, to url: URL) async throws -> TimeInterval {
            spoken.append(text)
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
            defer { try? FileManager.default.removeItem(at: scratch) }
            try NarrationAudio.writeFloat((0..<4_800).map { sin(Float($0) * 0.1) * 0.3 }, sampleRate: 24_000, to: scratch)
            return try NarrationAudio.encodeAAC(from: scratch, to: url)
        }
        func unload() { unloads += 1 }
    }

    func testNaturalVoiceReadsEveryPieceThenFreesItsMemory() async throws {
        let engine = StandInVoice()
        let output = NaturalSpeechOutput(voice: "af_heart", engine: engine)
        let finished = expectation(description: "read to the end")
        let text = "Pack tonight.\nThe ferry leaves at eight."
        output.start(text: text) { finished.fulfill() }
        await fulfillment(of: [finished], timeout: 20)
        await NaturalSpeechOutput.release()
        let spoken = await engine.spoken, unloads = await engine.unloads
        XCTAssertEqual(spoken, ["Pack tonight.", "The ferry leaves at eight."])
        XCTAssertEqual(unloads, 1)
    }

    func testStoppingTheNaturalVoiceFreesItsMemoryAndDoesNotReportAnEnd() async throws {
        let engine = StandInVoice()
        let output = NaturalSpeechOutput(voice: "af_heart", engine: engine)
        output.start(text: "One.\nTwo.\nThree.") { XCTFail("stopped, not finished") }
        await NaturalSpeechOutput.release()
        let unloads = await engine.unloads
        XCTAssertEqual(unloads, 1)
        try await Task.sleep(for: .milliseconds(300))
    }
}
