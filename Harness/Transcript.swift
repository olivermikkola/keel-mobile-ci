import Foundation

/// Speech in a file (a voice memo, a meeting, a lecture, a clip) as text with
/// times. Recognition itself is Apple's and lives in the app; this is the part
/// around it that Linux tests can check: where to cut a long recording, how to
/// join what the recogniser reports, and what the chat gets.
public enum Transcript {
    /// Longest recording Keel transcribes.
    public static let maxSeconds: TimeInterval = 90 * 60
    /// Largest audio file. An hour of a voice memo is about 30 MB, an hour of WAV about 600 MB.
    public static let maxFileBytes = 300 * 1024 * 1024
    /// A recording is read in pieces of about this long. The on-device recogniser
    /// is made for dictation, and loses words when one request runs for minutes.
    public static let chunkSeconds: TimeInterval = 50
    /// The cut is made at the quietest moment in this last part of a piece.
    public static let cutWindowSeconds: TimeInterval = 12
    /// A silence this long starts a new paragraph.
    public static let paragraphPause: TimeInterval = 1.2
    /// A paragraph this long ends at the next pause or full stop.
    public static let paragraphCharacters = 400
    /// Sent when the user attaches a recording and types nothing.
    public static let summaryPrompt = "Summarize this recording: the main points, what was decided and what needs doing. Answer in the language of the recording."

    private static let audioExtensions: Set<String> = ["m4a", "mp3", "wav", "aac", "caf", "aif", "aiff", "flac"]

    public static func isAudioFilename(_ name: String) -> Bool {
        audioExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// One recognised word or phrase; times are seconds from the start of the recording.
    public struct Word: Equatable, Sendable {
        public var text: String
        public var start: TimeInterval
        public var end: TimeInterval
        public var confidence: Float

        public init(_ text: String, start: TimeInterval, end: TimeInterval, confidence: Float = 1) {
            self.text = text
            self.start = start
            self.end = end
            self.confidence = confidence
        }
    }

    public struct Paragraph: Equatable, Sendable {
        public var start: TimeInterval
        public var text: String
    }

    // MARK: Cutting

    /// Where to cut a piece, as a sample index: the quietest 0.2 s in the last
    /// `cutWindowSeconds`, so a word is not split in two.
    public static func cut(_ samples: [Float], sampleRate: Int) -> Int {
        let window = max(1, sampleRate / 5), step = max(1, sampleRate / 20)
        let from = max(0, samples.count - Int(cutWindowSeconds) * sampleRate)
        guard samples.count - from >= window else { return samples.count }
        var best = samples.count, quietest = Float.greatestFiniteMagnitude
        var start = from
        while start + window <= samples.count {
            var energy: Float = 0
            for index in start..<(start + window) { energy += samples[index] * samples[index] }
            // `<=`: of equally quiet moments the last one, so pieces stay long.
            if energy <= quietest { quietest = energy; best = start + window / 2 }
            start += step
        }
        return best
    }

    // MARK: Joining

    /// Collects the results of one recognition request. The on-device
    /// recogniser may start over after a pause and report only the newest
    /// phrase from then on, so a result that does not continue the last one is
    /// kept beside it instead of replacing it.
    public struct Collector: Sendable {
        private var finished: [Word] = []
        private var current: [Word] = []
        private var phraseEnded = false

        public init() {}

        /// `phraseEnded`: the recogniser marked this result as the end of a phrase.
        public mutating func add(_ words: [Word], phraseEnded: Bool = false) {
            guard !words.isEmpty else { return }
            if startsOver(words) { finished += current }
            current = words
            self.phraseEnded = phraseEnded
        }

        public var words: [Word] { finished + current }

        private func startsOver(_ words: [Word]) -> Bool {
            guard let last = current.last, let first = words.first else { return false }
            // Final results carry real times; partial ones often report zero.
            if first.start > 0, last.end > 0, first.start >= last.end - 0.05 { return true }
            guard phraseEnded || words.count * 2 < current.count else { return false }
            return key(first) != key(current[0])
        }

        private func key(_ word: Word) -> String { word.text.lowercased().filter { $0.isLetter || $0.isNumber } }
    }

    /// Mean confidence of the words, to choose between languages; 0 when nothing was heard.
    public static func confidence(_ words: [Word]) -> Float {
        words.isEmpty ? 0 : words.reduce(0) { $0 + $1.confidence } / Float(words.count)
    }

    // MARK: Text

    public static func paragraphs(_ words: [Word]) -> [Paragraph] {
        var result: [Paragraph] = []
        var last: Word?
        for word in words {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let previous = last, let open = result.last {
                let pause = word.start - previous.end
                let long = open.text.count >= paragraphCharacters
                let sentenceEnded = open.text.last.map { ".!?".contains($0) } ?? false
                if pause < paragraphPause, !(long && (sentenceEnded || pause >= 0.4)), open.text.count < 2 * paragraphCharacters {
                    result[result.count - 1].text += " " + text
                    last = word
                    continue
                }
            }
            result.append(Paragraph(start: word.start, text: text))
            last = word
        }
        return result
    }

    /// `1:05`, or `1:02:05` from an hour on.
    public static func stamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let rest = String(format: "%02d", total % 60)
        guard total >= 3600 else { return "\(total / 60):\(rest)" }
        return "\(total / 3600):" + String(format: "%02d", total / 60 % 60) + ":\(rest)"
    }

    /// Paragraphs with the time each starts at, one per line. Text over
    /// `limit` characters is cut at a paragraph and says so.
    public static func body(_ words: [Word], missed: [ClosedRange<TimeInterval>] = [],
                            limit: Int = AttachmentLimits.maxExtractedChars) -> String {
        var lines = paragraphs(words).map { (start: $0.start, text: "[\(stamp($0.start))] \($0.text)") }
        lines += missed.map { (start: $0.lowerBound, text: "[\(stamp($0.lowerBound))–\(stamp($0.upperBound))] (could not be recognised)") }
        lines.sort { $0.start < $1.start }
        var result = "", used = 0
        for line in lines {
            guard used + line.text.count + 1 <= limit else {
                return result + "\n(The transcript is cut here at \(stamp(line.start)): it is longer than Keel can keep.)"
            }
            result += (result.isEmpty ? "" : "\n") + line.text
            used += line.text.count + 1
        }
        return result
    }

    /// What the chat gets for an attached recording.
    public static func document(name: String, seconds: TimeInterval, language: String, words: [Word],
                                missed: [ClosedRange<TimeInterval>] = []) -> String {
        "Transcript of \(name) (\(stamp(seconds))), language: \(language). Recognised on this device, so some words may be wrong. Speakers are not told apart.\n\n"
            + body(words, missed: missed)
    }

    /// `Meeting.m4a` → `Meeting transcript.txt`
    public static func filename(for name: String) -> String {
        let stem = (name as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        return (stem.isEmpty ? "Recording" : stem) + " transcript.txt"
    }
}
