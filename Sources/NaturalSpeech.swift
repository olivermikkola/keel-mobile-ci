import AVFoundation
import NaturalLanguage
import SwiftUI
import os
#if canImport(KeelHarness)
import KeelHarness
#endif

/// Which voice reads replies aloud.
enum ReplyVoice {
    /// Empty: Apple's voices. Otherwise a Kokoro voice id.
    static let key = "keel.replyVoice"
    /// Kokoro peaked at about 676 MB. It is used only where that fits beside
    /// whatever is loaded, so reading aloud never pushes out the chat model.
    static let kokoroBytes = 1_000_000_000

    /// The language a reply is written in, or nil when it is too short to tell.
    static func language(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(2_000)))
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence >= 0.6 else { return nil }
        return language.rawValue
    }

    /// Kokoro speaks English only; every other language gets an Apple voice.
    static func kokoroVoice(for text: String, chosen: String, offered: Set<String>, installed: Bool, freeBytes: Int) -> String? {
        guard !chosen.isEmpty, offered.contains(chosen), installed, freeBytes >= kokoroBytes, language(of: text) == "en" else { return nil }
        return chosen
    }

    static var freeBytes: Int {
        #if targetEnvironment(simulator)
        return .max
        #else
        return Int(os_proc_available_memory())
        #endif
    }

    /// Apple's voice for `text`: one that speaks its language, the best
    /// quality the user has downloaded. A Finnish reply on an English iPhone
    /// used to be read by an English voice.
    static func appleVoice(for text: String, locale: Locale = .current) -> AVSpeechSynthesisVoice? {
        let own = locale.identifier.replacingOccurrences(of: "_", with: "-")
        guard let language = language(of: text), let code = language.split(separator: "-").first.map(String.init),
              locale.language.languageCode?.identifier != code else {
            return AVSpeechSynthesisVoice(language: own)
        }
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.split(separator: "-").first.map(String.init) == code && !$0.voiceTraits.contains(.isNoveltyVoice)
        }
        if let better = voices.filter({ $0.quality != .default }).max(by: { $0.quality.rawValue < $1.quality.rawValue }) { return better }
        // `init(language:)` gives the system's own pick for a language and region.
        return voices.lazy.compactMap { AVSpeechSynthesisVoice(language: $0.language) }.first ?? AVSpeechSynthesisVoice(language: own)
    }
}

/// Starts a reply in the chosen voice; returns how to stop it.
@MainActor
enum SpeechOutput {
    static func start(_ text: String, finish: @escaping ReplySpeech.Finish) -> () -> Void {
        let chosen = UserDefaults.standard.string(forKey: ReplyVoice.key) ?? ""
        var hot = false
        if case .stop = ThermalPolicy.currentDecision() { hot = true }
        if !hot, let voice = ReplyVoice.kokoroVoice(for: text, chosen: chosen, offered: NarrationVoiceStore.availableVoiceIDs(),
                                                    installed: NarrationVoiceStore.isInstalled && NarrationVoiceStore.unsupportedReason == nil,
                                                    freeBytes: ReplyVoice.freeBytes) {
            let output = NaturalSpeechOutput(voice: voice)
            output.start(text: text, finish: finish)
            return { output.stop() }
        }
        let output = SystemSpeechOutput()
        output.start(text: text, finish: finish)
        return { output.stop() }
    }
}

/// Reads a reply with a Kokoro voice, a few sentences at a time: the next piece
/// is made while the current one plays, so a long reply starts quickly. If
/// Kokoro fails, Apple's voice reads the rest.
@MainActor
final class NaturalSpeechOutput: NSObject, AVAudioPlayerDelegate {
    private static weak var current: NaturalSpeechOutput?
    private static var unloading: Task<Void, Never>?

    private let voice: String
    private let engine: any NarrationSpeaking
    private var work: Task<Void, Never>?
    private var finish: ReplySpeech.Finish?
    private var player: AVAudioPlayer?
    private var played: CheckedContinuation<Void, Never>?
    private var fallback: SystemSpeechOutput?
    private var interruption: NSObjectProtocol?
    private var sessionOwned = false

    init(voice: String, engine: any NarrationSpeaking = NarrationEngine()) {
        self.voice = voice
        self.engine = engine
    }

    /// Stops reading and waits until Kokoro's memory is free, before a model loads.
    static func release() async {
        current?.stop()
        await unloading?.value
    }

    func start(text: String, finish: @escaping ReplySpeech.Finish) {
        self.finish = finish
        Self.current = self
        let session = AVAudioSession.sharedInstance()
        if (try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])) != nil {
            sessionOwned = true
            try? session.setActive(true)
        }
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                              object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.complete() }
        }
        let before = Self.unloading
        work = Task { [weak self] in
            await before?.value
            await self?.read(SpeechText.pieces(text))
        }
    }

    private func read(_ pieces: [String]) async {
        guard !pieces.isEmpty else { complete(); return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("reply-voice-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var next = Task { [engine, voice] in try await Self.make(pieces[0], 0, engine, voice, folder) }
        for index in pieces.indices {
            guard let file = try? await next.value else {
                if !Task.isCancelled { speakRest(pieces[index...].joined(separator: "\n")) }
                return
            }
            if Task.isCancelled { return }
            if index + 1 < pieces.count {
                next = Task { [engine, voice] in try await Self.make(pieces[index + 1], index + 1, engine, voice, folder) }
            }
            guard await play(file) else {
                next.cancel()
                if !Task.isCancelled { speakRest(pieces[index...].joined(separator: "\n")) }
                return
            }
            if Task.isCancelled { next.cancel(); return }
        }
        complete()
    }

    private static func make(_ text: String, _ index: Int, _ engine: any NarrationSpeaking, _ voice: String, _ folder: URL) async throws -> URL {
        try Task.checkCancellation()
        let file = folder.appendingPathComponent("\(index).m4a")
        _ = try await engine.speak(text, voice: voice, to: file)
        return file
    }

    /// Returns when the file has been heard or stopped; false when it cannot play.
    private func play(_ file: URL) async -> Bool {
        guard finish != nil, let player = try? AVAudioPlayer(contentsOf: file) else { return false }
        self.player = player
        player.delegate = self
        guard player.play() else { return false }
        await withCheckedContinuation { played = $0 }
        return true
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.playedOut() }
    }

    private func playedOut() {
        let waiting = played
        played = nil
        waiting?.resume()
    }

    private func speakRest(_ text: String) {
        guard let done = finish else { return }
        finish = nil
        cleanUp()
        let output = SystemSpeechOutput()
        fallback = output
        output.start(text: text, finish: done)
    }

    func stop() {
        finish = nil
        fallback?.stop(); fallback = nil
        cleanUp()
    }

    private func complete() {
        let done = finish
        finish = nil
        cleanUp()
        done?()
    }

    private func cleanUp() {
        work?.cancel()
        player?.stop(); player = nil
        playedOut()
        if let interruption { NotificationCenter.default.removeObserver(interruption); self.interruption = nil }
        if sessionOwned {
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try? session.setCategory(.soloAmbient)
            sessionOwned = false
        }
        guard work != nil else { return }
        work = nil
        let engine = engine, before = Self.unloading
        Self.unloading = Task { await before?.value; await engine.unload() }
    }
}

/// Customize → Reading aloud.
struct ReplyVoiceSection: View {
    @AppStorage(ReplyVoice.key) private var voice = ""
    @StateObject private var store = NarrationVoiceStore()

    var body: some View {
        Section {
            Picker("Voice", selection: $voice) {
                Text("Apple voices").tag("")
                if store.installed {
                    ForEach(NarrationVoicePack.voices, id: \.id) { Text($0.label).tag($0.id) }
                    ForEach(store.customVoices) { Text($0.name).tag($0.id) }
                }
            }
            .accessibilityIdentifier("replyVoicePicker")
        } header: { Text("Reading aloud") } footer: {
            Text(store.installed
                 ? "Kokoro voices sound more natural and read English replies. Other languages, and moments when this \(KeelDevice.name) is short of memory, use an Apple voice in the reply's language."
                 : store.unsupported
                 ? "Replies are read by an Apple voice in the reply's language."
                 : "Replies are read by an Apple voice in the reply's language. For more natural English voices, download the narration voice in Models.")
        }
        .onAppear {
            store.refreshCustomVoices()
            // A voice that was removed: show what is really used.
            if !voice.isEmpty, !store.installed || !NarrationVoiceStore.availableVoiceIDs().contains(voice) { voice = "" }
        }
    }
}

private extension NarrationVoiceStore {
    var unsupported: Bool { Self.unsupportedReason != nil }
}
