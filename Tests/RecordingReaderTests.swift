import AVFoundation
import XCTest
@testable import KeelMobile

private let finnish = Locale(identifier: "fi_FI")
private let english = Locale(identifier: "en_US")

/// Real audio files through the real reader; Apple's recogniser is replaced,
/// because the simulator has no offline speech model.
final class RecordingReaderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// 44.1 kHz stereo tone, silent in the given stretch, to check conversion and cutting.
    private func recording(seconds: Double, silent: Range<Double> = 0..<0, name: String = "Memo.wav") throws -> URL {
        let url = folder.appendingPathComponent(name)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(seconds * 44_100)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for channel in 0..<2 {
            let samples = try XCTUnwrap(buffer.floatChannelData?[channel])
            for index in 0..<Int(frames) {
                let time = Double(index) / 44_100
                samples[index] = silent.contains(time) ? 0 : Float(sin(time * 440 * 2 * .pi)) * 0.4
            }
        }
        try file.write(from: buffer)
        return url
    }

    private actor Calls {
        var lengths: [Double] = [], locales: [String] = []
        func add(_ samples: Int, _ locale: Locale) -> Int {
            lengths.append(Double(samples) / Double(RecordingReader.sampleRate)); locales.append(locale.identifier)
            return lengths.count
        }
    }

    func testLongRecordingIsReadInPiecesWithTimesFromTheStart() async throws {
        let url = try recording(seconds: 70, silent: 44..<45)
        let calls = Calls()
        var reader = RecordingReader()
        reader.languages = { [english] }
        reader.recognise = { samples, locale in
            let call = await calls.add(samples.count, locale)
            return [.init("part\(call)", start: 1, end: 1.5, confidence: 0.9)]
        }
        let heard = try await reader.read(url) { _ in }
        let lengths = await calls.lengths
        XCTAssertEqual(lengths.count, 2)
        XCTAssertEqual(lengths[0], 44.5, accuracy: 0.6, "cut in the silence")
        XCTAssertEqual(lengths.reduce(0, +), 70, accuracy: 0.1, "no sound is dropped")
        XCTAssertEqual(heard.words.map(\.text), ["part1", "part2"])
        XCTAssertEqual(heard.words[1].start, lengths[0] + 1, accuracy: 0.01)
        XCTAssertEqual(heard.seconds, 70, accuracy: 0.1)
        XCTAssertEqual(heard.language, "English")
    }

    func testPicksTheLanguageTheRecogniserIsSurestAbout() async throws {
        let url = try recording(seconds: 60)
        let calls = Calls()
        var reader = RecordingReader()
        reader.languages = { [english, finnish] }
        reader.recognise = { samples, locale in
            _ = await calls.add(samples.count, locale)
            return locale.identifier == "fi_FI" ? [.init("hei", start: 0, end: 1, confidence: 0.9)] : [.init("hey", start: 0, end: 1, confidence: 0.3)]
        }
        let heard = try await reader.read(url) { _ in }
        XCTAssertEqual(heard.language, "Finnish")
        XCTAssertEqual(heard.words.map(\.text), ["hei", "hei"])
        let locales = await calls.locales
        XCTAssertEqual(locales, ["en_US", "fi_FI", "fi_FI"], "the choice is made once")
    }

    func testAFailedPieceIsRetriedThenMarkedAndTheRestIsKept() async throws {
        let url = try recording(seconds: 70)
        let calls = Calls()
        var reader = RecordingReader()
        reader.languages = { [english] }
        reader.recognise = { samples, locale in
            if await calls.add(samples.count, locale) <= 2 { throw RecordingError.failed }
            return [.init("rest", start: 0, end: 1)]
        }
        let heard = try await reader.read(url) { _ in }
        XCTAssertEqual(heard.words.map(\.text), ["rest"])
        XCTAssertEqual(heard.missed.count, 1)
        XCTAssertEqual(heard.missed[0].lowerBound, 0)
    }

    func testSilenceAndFailureAreToldApart() async throws {
        let url = try recording(seconds: 2)
        var reader = RecordingReader()
        reader.languages = { [english] }
        reader.recognise = { _, _ in [] }
        do { _ = try await reader.read(url) { _ in }; XCTFail("silence") } catch { XCTAssertEqual(error as? RecordingError, .noSpeech) }
        reader.recognise = { _, _ in throw RecordingError.unavailable }
        do { _ = try await reader.read(url) { _ in }; XCTFail("failure") } catch { XCTAssertEqual(error as? RecordingError, .failed) }
        let broken = folder.appendingPathComponent("broken.m4a")
        try Data("not audio".utf8).write(to: broken)
        do { _ = try await reader.read(broken) { _ in }; XCTFail("broken") } catch { XCTAssertEqual(error as? RecordingError, .unreadable) }
    }

    func testAnAttachedRecordingBecomesATranscript() async throws {
        let url = try recording(seconds: 3, name: "Palaveri.wav")
        var reader = RecordingReader()
        reader.languages = { [finnish] }
        reader.recognise = { _, _ in [.init("Soitetaan", start: 0, end: 1), .init("Annalle.", start: 1, end: 2)] }
        let file = try await ImportedFileAttachment.load(from: url, hasVision: false, speech: reader)
        XCTAssertEqual(file.source, .audio)
        XCTAssertEqual(file.filename, "Palaveri transcript.txt")
        XCTAssertTrue(file.extractedText.contains("Transcript of Palaveri.wav (0:03), language: Finnish."), file.extractedText)
        XCTAssertTrue(file.extractedText.hasSuffix("[0:00] Soitetaan Annalle."))
        XCTAssertNil(file.imageID)
    }

    func testMatchesTheUsersLanguagesToSupportedOnes() {
        let locales = Set(["en_US", "en_GB", "fi_FI", "pt_BR"].map { Locale(identifier: $0) })
        XCTAssertEqual(RecordingReader.supported(["en-FI", "fi-FI", "en-GB", "xx"], among: locales).map(\.identifier), ["en_US", "fi_FI"])
        XCTAssertEqual(RecordingReader.supported(["en-GB", "pt-PT"], among: locales).map(\.identifier), ["en_GB", "pt_BR"])
    }

    #if DEBUG && targetEnvironment(simulator)
    func testSpeechInAClipReachesTheChatAndAFailureDoesNotRefuseTheClip() async throws {
        let draft = try await ShortVideoDraftFixture.make()
        let hasSound = try await !AVURLAsset(url: draft.video).loadTracks(withMediaType: .audio).isEmpty
        struct Says: RecordingReading {
            var error: Error?
            func read(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> RecordingText {
                if let error { throw error }
                return RecordingText(words: [.init("Look at that!", start: 0, end: 1)], seconds: 1, language: "English")
            }
        }
        let clip = try await ClipAttachment.load(from: draft.video, hasVision: false, photoDirectory: folder,
                                                 recognizer: MockTextRecognizer(stubbedText: "Lake"), speech: Says())
        XCTAssertTrue(clip.extractedText.contains(hasSound ? "[0:00] Look at that!" : "The clip has no sound."), clip.extractedText)
        let silent = try await ClipAttachment.load(from: draft.video, hasVision: false, photoDirectory: folder,
                                                   recognizer: MockTextRecognizer(stubbedText: "Lake"), speech: Says(error: RecordingError.permission))
        XCTAssertEqual(silent.source, .video)
        XCTAssertFalse(silent.extractedText.contains("Look at that!"))
    }
    #endif
}
