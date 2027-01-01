import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class MusicSketchTests: XCTestCase {
    private let rate = 8_000

    func testEveryMoodMakesAnEvenAudibleLoop() {
        for mood in MusicSketch.Mood.allCases {
            let loop = MusicSketch.compose(mood, seed: 7, sampleRate: rate)
            XCTAssertEqual(loop.seconds, 32 * 60 / mood.beatsPerMinute, accuracy: 0.01)
            XCTAssertEqual(loop.left.count, loop.right.count)
            let loudest = max(loop.left.map(abs).max()!, loop.right.map(abs).max()!)
            XCTAssertEqual(loudest, MusicSketch.peak, accuracy: 0.001)
            // No second is silent: a bed with holes in it sounds broken.
            for start in stride(from: 0, to: loop.left.count - rate, by: rate) {
                let energy = loop.left[start..<(start + rate)].reduce(Float(0)) { $0 + $1 * $1 } / Float(rate)
                XCTAssertGreaterThan(energy.squareRoot(), 0.02, "\(mood) at \(start / rate) s")
            }
            let offset = loop.left.reduce(0, +) / Float(loop.left.count)
            XCTAssertLessThan(abs(offset), 0.01)
        }
    }

    func testTheEndRunsIntoTheStartWithoutAClick() {
        for mood in MusicSketch.Mood.allCases {
            let loop = MusicSketch.compose(mood, seed: 3, sampleRate: rate)
            let steps = zip(loop.left, loop.left.dropFirst()).map { abs($1 - $0) }
            XCTAssertLessThanOrEqual(abs(loop.left[0] - loop.left.last!), steps.max()!, "\(mood)")
        }
    }

    func testTheSeedDecidesTheMusic() {
        let one = MusicSketch.compose(.upbeat, seed: 1, sampleRate: rate)
        XCTAssertEqual(one.left, MusicSketch.compose(.upbeat, seed: 1, sampleRate: rate).left)
        XCTAssertNotEqual(one.left, MusicSketch.compose(.upbeat, seed: 2, sampleRate: rate).left)
    }

    func testWavHeaderMatchesTheSamples() {
        let loop = MusicSketch.compose(.calm, seed: 1, sampleRate: rate)
        let wav = MusicSketch.wav(loop)
        XCTAssertEqual(wav.count, 44 + loop.left.count * 4)
        XCTAssertEqual(String(decoding: wav[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wav[36..<40], as: UTF8.self), "data")
        XCTAssertEqual(wav[24..<28].reversed().reduce(0) { $0 << 8 | Int($1) }, rate)
        XCTAssertEqual(wav[40..<44].reversed().reduce(0) { $0 << 8 | Int($1) }, loop.left.count * 4)
    }
}
