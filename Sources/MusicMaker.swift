import AVFoundation
import Foundation
#if canImport(KeelHarness)
import KeelHarness
#endif

/// Composes a background loop (`MusicSketch`) into a temporary WAV file.
enum MusicMaker {
    static func make(_ mood: MusicSketch.Mood, seed: UInt64 = .random(in: 0...UInt64.max)) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("music-\(UUID().uuidString).wav")
            try MusicSketch.wav(MusicSketch.compose(mood, seed: seed)).write(to: file, options: .atomic)
            return file
        }.value
    }
}

/// Plays the chosen music in a loop so the user can hear it before making the video.
@MainActor
final class MusicPreview: ObservableObject {
    @Published private(set) var playing = false
    private var player: AVAudioPlayer?

    func toggle(_ url: URL) {
        if playing { stop(); return }
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return }
        // Tapping Play is a request for sound, so the silent switch does not mute it.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: [.duckOthers])
        try? session.setActive(true)
        player.numberOfLoops = -1
        player.volume = 0.6
        self.player = player
        playing = player.play()
    }

    func stop() {
        guard let player else { return }
        player.stop()
        self.player = nil
        playing = false
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.soloAmbient)
    }
}
