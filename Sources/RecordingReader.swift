import AVFoundation
import Speech
import UIKit
#if canImport(KeelHarness)
import KeelHarness
#endif

/// Speech found in an audio or video file.
struct RecordingText: Sendable {
    var words: [Transcript.Word]
    /// Stretches the recogniser failed on, in seconds.
    var missed: [ClosedRange<TimeInterval>] = []
    var seconds: TimeInterval
    /// The language in English, for the model: "Finnish".
    var language: String
}

protocol RecordingReading: Sendable {
    func read(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> RecordingText
}

enum RecordingError: LocalizedError, Equatable {
    case unreadable, noSound, noSpeech, tooLong, permission, unavailable, failed

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Keel could not open this recording. It may be damaged or copy-protected."
        case .noSound: return "This file has no sound in it."
        case .noSpeech: return "No speech was heard in this recording."
        case .tooLong: return "This recording is too long. Keel can transcribe up to \(Int(Transcript.maxSeconds / 60)) minutes at a time."
        case .permission: return "Allow Speech Recognition for Keel in Settings to transcribe recordings."
        case .unavailable: return "Offline speech recognition is not available for your languages on this device. Turn on Dictation in Settings → General → Keyboard, and let its language download."
        case .failed: return "Speech recognition did not work on this recording. Try again."
        }
    }
}

/// Transcribes a file with Apple's on-device speech recognition, one piece at a
/// time. Nothing is sent anywhere: a language without offline support is refused.
struct RecordingReader: RecordingReading {
    static let sampleRate = 16_000
    /// The first piece with speech is tried in up to this many of the user's languages.
    static let maxLanguages = 3
    static let pieceTimeout: TimeInterval = 120

    typealias Recognise = @Sendable (_ samples: [Float], _ locale: Locale) async throws -> [Transcript.Word]
    /// Asks for permission and returns the languages to try, likeliest first.
    var languages: @Sendable () async throws -> [Locale] = { try await RecordingReader.deviceLanguages() }
    var recognise: Recognise = { try await RecordingReader.onDevice($0, locale: $1) }

    func read(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> RecordingText {
        let asset = AVURLAsset(url: url)
        guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0 else { throw RecordingError.unreadable }
        guard seconds <= Transcript.maxSeconds else { throw RecordingError.tooLong }
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { throw RecordingError.noSound }
        let candidates = try await languages()
        guard var language = candidates.first else { throw RecordingError.unavailable }
        try Task.checkCancellation()

        await Self.keepAwake(true)
        defer { Task { await Self.keepAwake(false) } }
        let audio = try PCMReader(asset: asset, track: track, sampleRate: Self.sampleRate)
        defer { audio.cancel() }

        var words: [Transcript.Word] = [], missed: [ClosedRange<TimeInterval>] = []
        var pending: [Float] = [], offset = 0, step = 0, languageChosen = candidates.count == 1
        let full = Int(Transcript.chunkSeconds) * Self.sampleRate
        while true {
            try Task.checkCancellation()
            while pending.count < full, let more = try audio.next() { pending += more }
            guard !pending.isEmpty else { break }
            let length = pending.count < full ? pending.count : Transcript.cut(pending, sampleRate: Self.sampleRate)
            let piece = Array(pending[..<length])
            pending.removeFirst(length)
            let start = Double(offset) / Double(Self.sampleRate), end = Double(offset + length) / Double(Self.sampleRate)
            offset += length

            switch ThermalPolicy.currentDecision(step: step) {
            case .stop: throw LocalModelError.thermal
            case .throttle(let pause): try await Task.sleep(nanoseconds: pause)
            case .proceed: break
            }
            step += 1
            do {
                var heard: [Transcript.Word] = []
                if languageChosen {
                    heard = try await patiently(piece, language)
                } else {
                    // Which language it is shows in how sure the recogniser is.
                    var failure: Error?, best: Float = 0
                    for candidate in candidates {
                        do {
                            let attempt = try await patiently(piece, candidate)
                            let score = Transcript.confidence(attempt)
                            if !attempt.isEmpty, heard.isEmpty || score > best {
                                heard = attempt; best = score; language = candidate
                            }
                        } catch is CancellationError { throw CancellationError() } catch { failure = error }
                    }
                    if heard.isEmpty, let failure { throw failure }
                    languageChosen = !heard.isEmpty
                }
                words += heard.map { .init($0.text, start: $0.start + start, end: $0.end + start, confidence: $0.confidence) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                missed.append(start...end)
            }
            progress(min(1, end / seconds))
        }
        guard !words.isEmpty else { throw missed.isEmpty ? RecordingError.noSpeech : RecordingError.failed }
        return RecordingText(words: words, missed: missed, seconds: seconds, language: Self.name(of: language))
    }

    /// Recognition stops when the user leaves the app, so a piece that failed
    /// is tried once more after they are back.
    private func patiently(_ piece: [Float], _ locale: Locale) async throws -> [Transcript.Word] {
        do {
            try await Self.untilActive()
            return try await recognise(piece, locale)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try await Self.untilActive()
            return try await recognise(piece, locale)
        }
    }

    private static func untilActive() async throws {
        while await MainActor.run(body: { UIApplication.shared.applicationState == .background }) {
            try await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    @MainActor private static func keepAwake(_ on: Bool) { UIApplication.shared.isIdleTimerDisabled = on }

    static func name(of locale: Locale) -> String {
        guard let code = locale.language.languageCode?.identifier else { return locale.identifier }
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
    }

    // MARK: Apple's recogniser

    /// The device's language, then its other languages and keyboards: someone
    /// with an English iPhone and a Finnish keyboard gets both.
    static func deviceLanguages() async throws -> [Locale] {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else { throw RecordingError.permission }
        let keyboards = await MainActor.run { UITextInputMode.activeInputModes.compactMap(\.primaryLanguage) }
        let wanted = [Locale.current.identifier] + Locale.preferredLanguages + keyboards
        let found = supported(wanted, among: SFSpeechRecognizer.supportedLocales())
            .filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true }
        guard !found.isEmpty else { throw RecordingError.unavailable }
        return Array(found.prefix(maxLanguages))
    }

    /// One supported locale per wanted language, in the wanted order: the same
    /// region when there is one ("en_GB"), otherwise the language alone ("en_FI" → an English one).
    static func supported(_ wanted: [String], among locales: Set<Locale>) -> [Locale] {
        let sorted = locales.sorted { $0.identifier < $1.identifier }
        var seen = Set<String>(), result: [Locale] = []
        for locale in wanted.map({ Locale(identifier: $0) }) {
            guard let code = locale.language.languageCode?.identifier, !seen.contains(code) else { continue }
            let same = sorted.filter { $0.language.languageCode?.identifier == code }
            guard let match = same.first(where: { $0.region == locale.region })
                    ?? same.first(where: { $0.region?.identifier == "US" }) ?? same.first else { continue }
            seen.insert(code)
            result.append(match)
        }
        return result
    }

    private static func onDevice(_ samples: [Float], locale: Locale) async throws -> [Transcript.Word] {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { throw RecordingError.unavailable }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true   // the final result alone can miss what came before a pause
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = await DictationWords.vocabulary()
        let job = RecognitionJob(recognizer: recognizer)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                job.start(request, buffer: buffer, timeout: pieceTimeout, continuation)
            }
        } onCancel: { job.finish(.failure(CancellationError())) }
    }
}

/// One recognition request, answered exactly once.
private final class RecognitionJob: @unchecked Sendable {
    private let lock = NSLock()
    private let recognizer: SFSpeechRecognizer
    private var heard = Transcript.Collector()
    private var task: SFSpeechRecognitionTask?
    private var continuation: CheckedContinuation<[Transcript.Word], Error>?
    private var early: Result<[Transcript.Word], Error>?

    init(recognizer: SFSpeechRecognizer) { self.recognizer = recognizer }

    func start(_ request: SFSpeechAudioBufferRecognitionRequest, buffer: AVAudioPCMBuffer, timeout: TimeInterval,
               _ continuation: CheckedContinuation<[Transcript.Word], Error>) {
        lock.lock()
        if let early { lock.unlock(); continuation.resume(with: early); return }
        self.continuation = continuation
        lock.unlock()
        let task = recognizer.recognitionTask(with: request) { [self] result, error in
            if let result { add(result) }
            if let error { fail(error) } else if result?.isFinal == true { finish(.success(words)) }
        }
        lock.lock()
        let over = self.continuation == nil
        if !over { self.task = task }
        lock.unlock()
        if over { task.cancel(); return }
        request.append(buffer)
        request.endAudio()
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish(.failure(RecordingError.failed))
        }
    }

    private var words: [Transcript.Word] { lock.lock(); defer { lock.unlock() }; return heard.words }

    private func add(_ result: SFSpeechRecognitionResult) {
        let words = result.bestTranscription.segments.map {
            Transcript.Word($0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration, confidence: $0.confidence)
        }
        lock.lock()
        heard.add(words, phraseEnded: result.speechRecognitionMetadata != nil)
        lock.unlock()
    }

    private func fail(_ error: Error) {
        let error = error as NSError
        // 1110 is "No speech detected": silence, or the quiet end of a piece.
        let silence = error.domain == "kAFAssistantErrorDomain" && error.code == 1110
        finish(silence ? .success(words) : .failure(error))
    }

    func finish(_ result: Result<[Transcript.Word], Error>) {
        lock.lock()
        let waiting = continuation, running = task
        continuation = nil; task = nil
        if waiting == nil, early == nil { early = result }
        lock.unlock()
        guard let waiting else { return }
        if case .failure = result { running?.cancel() }
        waiting.resume(with: result)
    }
}

/// A file's sound as 16 kHz mono samples, read a little at a time.
private final class PCMReader {
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput

    init(asset: AVAsset, track: AVAssetTrack, sampleRate: Int) throws {
        guard let reader = try? AVAssetReader(asset: asset) else { throw RecordingError.unreadable }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw RecordingError.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw RecordingError.unreadable }
        self.reader = reader
        self.output = output
    }

    /// The next samples, or nil at the end.
    func next() throws -> [Float]? {
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let bytes = CMBlockBufferGetDataLength(block)
            guard bytes >= MemoryLayout<Float>.size else { continue }
            var samples = [Float](repeating: 0, count: bytes / MemoryLayout<Float>.size)
            let status = samples.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { throw RecordingError.unreadable }
            return samples
        }
        guard reader.status != .failed else { throw RecordingError.unreadable }
        return nil
    }

    func cancel() { reader.cancelReading() }
}
