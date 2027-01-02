import Foundation

/// Short instrumental loops for the background of a video, composed and played
/// by code: chords, a bass, a small melody and light drums, put together from a
/// mood and a seed. No model, no download and no recording is used, so there is
/// nothing to license and it works on every device. It is a bed under a voice,
/// not a song.
public enum MusicSketch {
    public enum Mood: String, CaseIterable, Codable, Sendable, Identifiable {
        case calm, dreamy, upbeat, playful, dramatic

        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

        var beatsPerMinute: Double {
            switch self {
            case .calm: return 76
            case .dreamy: return 66
            case .upbeat: return 112
            case .playful: return 104
            case .dramatic: return 84
            }
        }

        /// Semitones of the scale above the root.
        var scale: [Int] {
            switch self {
            case .calm, .upbeat, .playful: return [0, 2, 4, 5, 7, 9, 11]
            case .dreamy: return [0, 2, 4, 6, 7, 9, 11]
            case .dramatic: return [0, 2, 3, 5, 7, 8, 10]
            }
        }

        /// Chords as scale steps, one per bar.
        var progressions: [[Int]] {
            switch self {
            case .calm: return [[0, 4, 5, 3], [0, 3, 5, 4], [0, 5, 3, 4]]
            case .dreamy: return [[0, 1, 0, 4], [0, 4, 1, 0], [5, 1, 0, 4]]
            case .upbeat: return [[0, 4, 5, 3], [5, 3, 0, 4], [0, 3, 4, 3]]
            case .playful: return [[0, 3, 0, 4], [0, 5, 3, 4], [0, 4, 3, 4]]
            case .dramatic: return [[0, 5, 2, 6], [0, 3, 5, 6], [0, 6, 5, 6]]
            }
        }
    }

    public static let bars = 8
    public static let sampleRate = 32_000
    /// Loudest sample. The renderer turns the bed down further (`MusicBed`).
    public static let peak: Float = 0.7

    /// Left and right samples of a loop: its end runs into its start without a
    /// gap, because notes that ring past the end are heard at the beginning.
    public struct Loop: Sendable {
        public var left: [Float]
        public var right: [Float]
        public let sampleRate: Int
        public var seconds: TimeInterval { Double(left.count) / Double(sampleRate) }
    }

    public static func compose(_ mood: Mood, seed: UInt64, sampleRate: Int = sampleRate) -> Loop {
        var dice = Dice(seed: seed)
        let beat = 60 / mood.beatsPerMinute, bar = 4 * beat
        var mix = Mixer(frames: Int((Double(bars) * bar * Double(sampleRate)).rounded()), sampleRate: sampleRate)
        let root = 48 + dice.below(7)   // C3 to F#3
        let chords = mood.progressions[dice.below(mood.progressions.count)]
        let motifs = (0..<2).map { _ in motif(mood, &dice) }

        for index in 0..<bars {
            let at = Double(index) * bar, chord = chords[index % chords.count]
            let tones = [0, 2, 4, 6].map { pitch(chord + $0, mood, root) }
            // The seventh is left out where it would sound tense under a voice.
            let pad = mood == .calm || mood == .dreamy ? tones : Array(tones.prefix(3))
            for (voice, tone) in pad.enumerated() {
                mix.note(tone, at: at, length: bar, sound: .pad, gain: 0.10, pan: Float(voice) * 0.4 - 0.5)
            }
            bass(mood, &mix, pitch(chord, mood, root) - 12, at: at, beat: beat)
            // A A B A: the ear needs something that comes back.
            let shape = motifs[index % 4 == 2 ? 1 : 0]
            // The first pass of the loop leaves room; the second adds the drums.
            for note in shape where index >= 2 || note.beat < 2 {
                mix.note(pitch(chord + note.step, mood, root) + 12, at: at + note.beat * beat, length: note.beats * beat,
                         sound: mood == .dramatic ? .bow : .pluck, gain: 0.16 * note.accent, pan: note.beat.truncatingRemainder(dividingBy: 2) < 1 ? -0.3 : 0.3)
            }
            if index >= 2 { drums(mood, &mix, at: at, beat: beat, fill: index == bars - 1, &dice) }
        }
        return mix.finish(echo: 0.75 * beat, amount: mood == .dreamy ? 0.38 : mood == .playful ? 0.14 : 0.24)
    }

    /// A stereo 16-bit WAV file.
    public static func wav(_ loop: Loop) -> Data {
        var data = Data(capacity: 44 + loop.left.count * 4)
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(loop.left.count * 4)
        data.append(contentsOf: Array("RIFF".utf8)); put(36 + bytes); data.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(2)); put(UInt32(loop.sampleRate)); put(UInt32(loop.sampleRate * 4))
        put(UInt16(4)); put(UInt16(16)); data.append(contentsOf: Array("data".utf8)); put(bytes)
        for index in loop.left.indices {
            put(Int16(max(-1, min(1, loop.left[index])) * 32_767))
            put(Int16(max(-1, min(1, loop.right[index])) * 32_767))
        }
        return data
    }

    // MARK: Parts

    private struct MotifNote { let beat: Double, beats: Double, step: Int, accent: Float }

    /// One bar of melody on chord tones, with a passing note now and then.
    private static func motif(_ mood: Mood, _ dice: inout Dice) -> [MotifNote] {
        let grid: [Double]
        switch mood {
        case .calm: grid = [0, 1, 1.5, 2.5, 3]
        case .dreamy: grid = [0, 1.5, 3]
        case .upbeat: grid = [0, 0.5, 1.5, 2, 2.5, 3.5]
        case .playful: grid = [0, 0.75, 1, 2, 2.75, 3, 3.5]
        case .dramatic: grid = [0, 2]
        }
        var step = [0, 2, 4][dice.below(3)]
        return grid.enumerated().compactMap { index, beat in
            if index > 0, dice.below(6) == 0 { return nil }   // a rest
            step = max(0, min(9, step + [-2, -2, 2, 2, 4, -1, 1][dice.below(7)]))
            // Strong beats land on the chord.
            if beat == beat.rounded(), step % 2 == 1, step < 8 { step -= 1 }
            let next = index + 1 < grid.count ? grid[index + 1] : 4
            let length = mood == .playful ? 0.3 : (next - beat)
            return MotifNote(beat: beat, beats: length, step: step, accent: index == 0 ? 1 : 0.75)
        }
    }

    private static func bass(_ mood: Mood, _ mix: inout Mixer, _ tone: Int, at: Double, beat: Double) {
        let hits: [(Double, Double)]
        switch mood {
        case .calm, .dreamy: hits = [(0, 4)]
        case .dramatic: hits = [(0, 1.5), (1.5, 0.5), (2, 2)]
        case .upbeat: hits = [(0, 1), (1.5, 0.5), (2, 1), (3.5, 0.5)]
        case .playful: hits = [(0, 0.5), (2, 0.5)]
        }
        for (start, length) in hits { mix.note(tone, at: at + start * beat, length: length * beat, sound: .bass, gain: 0.2, pan: 0) }
    }

    private static func drums(_ mood: Mood, _ mix: inout Mixer, at: Double, beat: Double, fill: Bool, _ dice: inout Dice) {
        switch mood {
        case .calm, .dreamy: return
        case .upbeat:
            for hit in [0.0, 2, 2.5] { mix.kick(at: at + hit * beat, gain: 0.30) }
            for hit in [1.0, 3] { mix.noise(at: at + hit * beat, length: 0.11, gain: 0.10, &dice) }
            for hit in stride(from: 0.5, to: 4, by: 1) { mix.noise(at: at + hit * beat, length: 0.035, gain: 0.07, &dice) }
        case .playful:
            mix.kick(at: at, gain: 0.22)
            for hit in [1.0, 2, 3] + (fill ? [3.5] : []) { mix.noise(at: at + hit * beat, length: 0.05, gain: 0.07, &dice) }
        case .dramatic:
            for hit in [0.0, 1.5] + (fill ? [3, 3.5] : []) { mix.kick(at: at + hit * beat, gain: 0.34) }
        }
    }

    /// MIDI note of a scale step above the root.
    private static func pitch(_ step: Int, _ mood: Mood, _ root: Int) -> Int {
        root + mood.scale[step % 7] + 12 * (step / 7)
    }

    // MARK: Sound

    private enum Sound { case pad, pluck, bow, bass }

    /// SplitMix64: the same seed gives the same music on every device.
    struct Dice {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func below(_ limit: Int) -> Int { Int(next() % UInt64(limit)) }
        mutating func noise() -> Float { Float(next() >> 40) / Float(1 << 23) - 1 }
    }

    private struct Mixer {
        var left: [Float], right: [Float]
        let rate: Double

        init(frames: Int, sampleRate: Int) {
            left = [Float](repeating: 0, count: frames); right = left
            rate = Double(sampleRate)
        }

        mutating func note(_ midi: Int, at: Double, length: Double, sound: Sound, gain: Float, pan: Float) {
            let frequency = 440 * pow(2, Double(midi - 69) / 12)
            let attack: Double, tail: Double, decay: Double
            let partials: [(ratio: Double, level: Float)]
            switch sound {
            case .pad: (attack, tail, decay) = (0.5, 0.9, 0); partials = [(0.998, 0.5), (1.002, 0.5), (2, 0.16), (3, 0.05)]
            case .bow: (attack, tail, decay) = (0.18, 0.5, 0); partials = [(0.999, 0.5), (1.001, 0.5), (2, 0.3), (3, 0.14), (4, 0.06)]
            case .bass: (attack, tail, decay) = (0.012, 0.12, 0.9); partials = [(1, 0.9), (2, 0.22), (3, 0.05)]
            case .pluck: (attack, tail, decay) = (0.004, 0.25, 3.2); partials = [(1, 0.8), (2, 0.22), (4, 0.08)]
            }
            let first = Int(at * rate), hold = Int(length * rate), release = Int(tail * rate)
            for partial in partials where frequency * partial.ratio < rate * 0.45 {
                let step = 2 * Double.pi * frequency * partial.ratio / rate
                // Higher partials die sooner, as on a real string.
                let fade = Float(exp(-decay * max(1, partial.ratio) / rate))
                var level: Float = gain * partial.level, phase = 0.0
                for frame in 0..<(hold + release) {
                    let rise = min(1, Float(frame) / Float(attack * rate))
                    let fall = frame < hold ? 1 : 1 - Float(frame - hold) / Float(release)
                    add(Float(sin(phase)) * level * rise * fall * fall, at: first + frame, pan: pan)
                    phase += step
                    level *= fade
                }
            }
        }

        mutating func kick(at: Double, gain: Float) {
            let first = Int(at * rate), frames = Int(0.28 * rate)
            var phase = 0.0
            for frame in 0..<frames {
                let time = Double(frame) / rate
                phase += 2 * .pi * (46 + 90 * exp(-time * 38)) / rate
                let start = min(1, Float(time / 0.002)), end = min(1, Float(frames - frame) / Float(0.02 * rate))
                add(Float(sin(phase) * exp(-time * 13)) * gain * start * end, at: first + frame, pan: 0)
            }
        }

        mutating func noise(at: Double, length: Double, gain: Float, _ dice: inout Dice) {
            let first = Int(at * rate), frames = Int(length * 4 * rate)
            var last: Float = 0
            for frame in 0..<frames {
                let white = dice.noise()
                let bright = (white - last) * 0.5   // keeps the hiss, drops the rumble
                last = white
                add(bright * gain * Float(exp(-Double(frame) / rate / length)) * (1 - Float(frame) / Float(frames)), at: first + frame, pan: 0.15)
            }
        }

        /// Past the end of the loop is its beginning.
        private mutating func add(_ value: Float, at frame: Int, pan: Float) {
            let index = frame % left.count
            left[index] += value * (1 - max(0, pan) * 0.7)
            right[index] += value * (1 + min(0, pan) * 0.7)
        }

        /// Echo from side to side, also around the loop, then an even level.
        func finish(echo: Double, amount: Float) -> Loop {
            var outLeft = left, outRight = right
            let count = left.count
            for (repeatIndex, level) in [amount, amount * amount, amount * amount * amount].enumerated() {
                let delay = Int(echo * rate) * (repeatIndex + 1)
                for index in 0..<count {
                    let from = (index + count - delay % count) % count
                    outLeft[index] += (repeatIndex % 2 == 0 ? right : left)[from] * level
                    outRight[index] += (repeatIndex % 2 == 0 ? left : right)[from] * level
                }
            }
            let loudest = zip(outLeft, outRight).reduce(Float(0)) { max($0, abs($1.0), abs($1.1)) }
            let scale = loudest > 0 ? MusicSketch.peak / loudest : 0
            return Loop(left: outLeft.map { $0 * scale }, right: outRight.map { $0 * scale }, sampleRate: Int(rate))
        }
    }
}
