import XCTest
import Speech
import SwiftUI
@testable import KeelMobile

@MainActor
final class OfflineDictationTests: XCTestCase {
    func testRequestRequiresOfflineRecognition() {
        let request = SpeechCapture.offlineRequest()
        XCTAssertTrue(request.requiresOnDeviceRecognition)
        XCTAssertTrue(request.shouldReportPartialResults)
    }

    func testPartialFinalAndStopKeepTextAndReleaseSession() async {
        var callback: OfflineDictation.Update?
        var stops = 0
        let dictation = OfflineDictation { update in
            callback = update
            return { stops += 1 }
        }
        await dictation.start()
        XCTAssertTrue(dictation.recording)
        callback?("Hello", false, nil)
        XCTAssertEqual(dictation.text, "Hello")
        callback?("Hello world", true, nil)
        XCTAssertEqual(dictation.text, "Hello world")
        XCTAssertFalse(dictation.recording)
        XCTAssertEqual(stops, 1)
        callback?("stale callback", false, nil)
        XCTAssertEqual(dictation.text, "Hello world")
        dictation.stop()
        XCTAssertEqual(stops, 1)
    }

    func testFinishClosesTheMicrophoneAndWaitsForTheRatedResult() async {
        var update: OfflineDictation.Update?
        var rate: (([DictationCheck.Heard]) -> Void)?
        var stops = 0, finishes = 0
        let dictation = OfflineDictation(source: .init { callback, heard in
            update = callback; rate = heard
            return .init(stop: { stops += 1 }, finish: { finishes += 1 })
        })
        dictation.checksWords = true
        await dictation.start()
        update?("Carrot soap", false, nil)
        dictation.finish()
        XCTAssertFalse(dictation.recording)
        XCTAssertTrue(dictation.finishing)
        XCTAssertEqual([finishes, stops], [1, 0])
        update?("", false, nil)
        XCTAssertEqual(dictation.text, "Carrot soap", "An empty last result does not take back the words")
        rate?([.init(word: "Carrot", confidence: 0.9, alternatives: []), .init(word: "soap", confidence: 0.2, alternatives: ["soup"])])
        update?("Carrot soap", true, nil)
        XCTAssertFalse(dictation.active)
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(dictation.doubts.map(\.word), ["soap"])
        XCTAssertEqual(dictation.doubts.first?.alternatives, ["soup"])
        XCTAssertNil(dictation.error)
        await dictation.start()
        XCTAssertTrue(dictation.doubts.isEmpty, "A new dictation starts clean")
        dictation.stop()
    }

    func testFinishGivesUpWhenNoLastResultComes() async throws {
        var stops = 0
        let dictation = OfflineDictation(source: .init { update, _ in
            update("Kept", false, nil)
            return .init(stop: { stops += 1 }, finish: {})
        })
        await dictation.start()
        dictation.finish()
        for _ in 0..<100 where dictation.active { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(dictation.active)
        XCTAssertEqual(dictation.text, "Kept")
        XCTAssertEqual(stops, 1)
    }

    func testPermissionCompletionAfterDismissCannotKeepMicrophoneOpen() async {
        var permission: CheckedContinuation<Void, Never>?
        var stops = 0
        let dictation = OfflineDictation { _ in
            await withCheckedContinuation { permission = $0 }
            return { stops += 1 }
        }
        let start = Task { await dictation.start() }
        for _ in 0..<50 where permission == nil { await Task.yield() }
        XCTAssertTrue(dictation.preparing)
        dictation.stop()
        permission?.resume()
        await start.value
        XCTAssertFalse(dictation.recording)
        XCTAssertFalse(dictation.preparing)
        XCTAssertEqual(stops, 1)
    }

    func testPermissionAlertInactivityDoesNotAbortPreparationButRecordingStops() async {
        var permission: CheckedContinuation<Void, Never>?
        var stops = 0
        let dictation = OfflineDictation { _ in
            await withCheckedContinuation { permission = $0 }
            return { stops += 1 }
        }
        let start = Task { await dictation.start() }
        for _ in 0..<50 where permission == nil { await Task.yield() }
        XCTAssertTrue(dictation.preparing)
        XCTAssertFalse(dictation.sceneDidChange(.inactive))
        XCTAssertTrue(dictation.preparing)
        permission?.resume()
        await start.value
        XCTAssertTrue(dictation.recording)
        XCTAssertTrue(dictation.sceneDidChange(.inactive))
        XCTAssertFalse(dictation.recording)
        XCTAssertEqual(stops, 1)
    }

    func testUnavailableDoesNotRecordAndShowsError() async {
        let dictation = OfflineDictation { _ in throw DictationError.unavailable }
        await dictation.start()
        XCTAssertFalse(dictation.recording)
        XCTAssertFalse(dictation.preparing)
        XCTAssertTrue(dictation.error?.contains("Offline dictation is unavailable") == true)
    }

    func testInterruptionKeepsPartialTextAndStops() async {
        var callback: OfflineDictation.Update?
        var stops = 0
        let dictation = OfflineDictation { update in callback = update; return { stops += 1 } }
        await dictation.start()
        callback?("My draft", false, nil)
        callback?(nil, true, "Interrupted")
        XCTAssertEqual(dictation.text, "My draft")
        XCTAssertEqual(dictation.error, "Interrupted")
        XCTAssertEqual(stops, 1)
        XCTAssertFalse(dictation.recording)
        print("Dictation lifecycle proof: partial/final text, stale callbacks, delayed permission, unavailable recognizer and interruption verified with injected capture. Real microphone/offline accuracy requires an iPhone.")
    }
}
