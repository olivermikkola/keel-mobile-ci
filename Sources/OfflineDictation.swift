import SwiftUI
import Speech
import AVFoundation
#if canImport(Contacts)
import Contacts
#endif
#if canImport(KeelHarness)
import KeelHarness
#endif

/// Session state is separate from microphone access so cancellation and stale callbacks are testable.
@MainActor
final class OfflineDictation: ObservableObject {
    typealias Update = (String?, Bool, String?) -> Void
    /// A running capture. `finish` stops the microphone but lets the last result
    /// arrive: only that one rates its words.
    struct Capture {
        let stop: () -> Void
        var finish: (() -> Void)? = nil
    }
    struct Source {
        let begin: (@escaping Update, @escaping ([DictationCheck.Heard]) -> Void) async throws -> Capture
    }
    @Published private(set) var text = ""
    @Published private(set) var recording = false
    @Published private(set) var preparing = false
    @Published private(set) var error: String?
    /// The microphone is off and the last result is on its way.
    @Published private(set) var finishing = false
    /// Words worth a look before sending (`DictationCheck`).
    @Published var doubts: [DictationCheck.Doubt] = []
    /// The message box checks words; a spoken conversation does not.
    var checksWords = false
    static let finishSeconds = 2.0
    private var generation = UUID()
    private var deadline: Task<Void, Never>?
    private let source: Source
    private var capture: Capture?

    convenience init(begin: @escaping (@escaping Update) async throws -> () -> Void) {
        self.init(source: Source { update, _ in Capture(stop: try await begin(update)) })
    }

    init(source: Source? = nil) {
        #if DEBUG && targetEnvironment(simulator)
        // UI tests: words arrive without a microphone or a permission alert.
        if source == nil, ProcessInfo.processInfo.arguments.contains("--chat-appearance-fixture") {
            self.source = Source { update, heard in
                Task { @MainActor in update("Hello from dictation", false, nil) }
                return Capture(stop: {}, finish: {
                    heard([.init(word: "Hello", confidence: 0.9, alternatives: []), .init(word: "from", confidence: 0.9, alternatives: []),
                           .init(word: "dictation", confidence: 0.2, alternatives: ["the station"])])
                    update("Hello from dictation", true, nil)
                })
            }
            return
        }
        #endif
        self.source = source ?? Source { update, heard in
            let capture = SpeechCapture()
            try await capture.start(update: update, heard: heard)
            return Capture(stop: { capture.stop() }, finish: { capture.finish() })
        }
    }

    var active: Bool { recording || preparing || finishing }

    /// The message box while dictating: what was typed before, then the words so far.
    nonisolated static func merged(base: String, spoken: String) -> String {
        guard !spoken.isEmpty else { return base }
        guard !base.isEmpty else { return spoken }
        return base + (base.last?.isWhitespace == true ? "" : " ") + spoken
    }

    func start() async {
        guard !active else { return }
        let token = UUID(); generation = token
        preparing = true; error = nil; text = ""; doubts = []
        do {
            let capture = try await source.begin({ [weak self] text, final, error in
                guard let self, self.generation == token else { return }
                // While finishing, an empty result or an error must not take back the words.
                if let text, !(self.finishing && text.isEmpty) { self.text = String(text.prefix(16_384)) }
                if let error, !self.finishing { self.error = error }
                if final || error != nil { self.stop() }
            }, { [weak self] heard in
                guard let self, self.generation == token, self.checksWords else { return }
                self.doubts = DictationCheck.doubts(in: heard)
            })
            guard generation == token else { capture.stop(); return }
            self.capture = capture; preparing = false; recording = true
            deadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                guard let self else { return }
                if self.checksWords { self.finish() } else { self.stop() }
            }
        } catch {
            guard generation == token else { return }
            self.error = error.localizedDescription; preparing = false
        }
    }

    @discardableResult
    func sceneDidChange(_ phase: ScenePhase) -> Bool {
        // System permission alerts make the scene inactive while preparing.
        // Keep that permission flow alive; backgrounding always cancels it.
        guard phase == .background || (phase == .inactive && recording) else { return false }
        stop()
        return true
    }

    /// Stops listening and waits a moment for the last, rated result.
    func finish() {
        guard recording, let finishCapture = capture?.finish else { stop(); return }
        finishing = true; recording = false
        deadline?.cancel()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(Self.finishSeconds)) } catch { return }
            self?.stop()
        }
        finishCapture()
    }

    func stop() {
        generation = UUID(); preparing = false; recording = false; finishing = false
        deadline?.cancel(); deadline = nil
        capture?.stop(); capture = nil
    }
}

enum DictationError: LocalizedError {
    case unavailable, permission
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Offline dictation is unavailable for your current language on this device. Check the downloaded dictation languages in Settings."
        case .permission: return "Allow Microphone and Speech Recognition for Keel in Settings to dictate."
        }
    }
}

@MainActor
final class SpeechCapture {
    private let engine = AVAudioEngine()
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognizer: SFSpeechRecognizer?
    private var tapped = false
    private var sessionOwned = false
    private var oldCategory: AVAudioSession.Category?
    private var oldMode: AVAudioSession.Mode?
    private var oldOptions: AVAudioSession.CategoryOptions = []
    private var interruption: NSObjectProtocol?

    static func offlineRequest() -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        return request
    }

    func start(update: @escaping OfflineDictation.Update,
               heard: @escaping ([DictationCheck.Heard]) -> Void = { _ in }) async throws {
        guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.supportsOnDeviceRecognition,
              recognizer.isAvailable else { throw DictationError.unavailable }
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard speech == .authorized else { throw DictationError.permission }
        try Task.checkCancellation()
        let microphone = await withCheckedContinuation { continuation in
            if #available(iOS 17.0, *) {
                AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
            } else {
                AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
            }
        }
        guard microphone else { throw DictationError.permission }
        try Task.checkCancellation()
        guard recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else { throw DictationError.unavailable }
        let request = Self.offlineRequest()
        request.contextualStrings = await DictationWords.vocabulary()
        try Task.checkCancellation()
        self.request = request; self.recognizer = recognizer
        let session = AVAudioSession.sharedInstance()
        oldCategory = session.category; oldMode = session.mode; oldOptions = session.categoryOptions
        do {
            try session.setCategory(.record, mode: .measurement, options: [])
            sessionOwned = true
            try session.setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw DictationError.unavailable }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
            tapped = true
            task = recognizer.recognitionTask(with: request) { result, error in
                let text = result?.bestTranscription.formattedString
                let final = result?.isFinal ?? false
                let message = error?.localizedDescription
                let words = final ? result?.bestTranscription.segments.map {
                    DictationCheck.Heard(word: $0.substring, confidence: $0.confidence, alternatives: $0.alternativeSubstrings)
                } : nil
                Task { @MainActor in
                    if let words { heard(words) }
                    update(text, final, message)
                }
            }
            interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                   object: nil, queue: .main) { _ in
                Task { @MainActor in update(nil, true, "Dictation was interrupted. Your text is kept.") }
            }
            engine.prepare(); try engine.start()
        } catch { stop(); throw error }
    }

    /// Closes the microphone and asks for the last result.
    func finish() {
        engine.stop()
        if tapped { engine.inputNode.removeTap(onBus: 0); tapped = false }
        request?.endAudio(); task?.finish()
    }

    func stop() {
        engine.stop()
        if tapped { engine.inputNode.removeTap(onBus: 0); tapped = false }
        request?.endAudio(); task?.cancel(); task = nil; request = nil; recognizer = nil
        if let interruption { NotificationCenter.default.removeObserver(interruption); self.interruption = nil }
        if sessionOwned {
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            if let oldCategory, let oldMode { try? session.setCategory(oldCategory, mode: oldMode, options: oldOptions) }
            sessionOwned = false
        }
    }
}

/// The words recognition should expect: the user's own list and, if they turned
/// it on, first names from Contacts. All of it stays with on-device recognition.
enum DictationWords {
    static let ownKey = "keel.dictationWords"
    static let contactsKey = "keel.dictationContactNames"

    static func vocabulary(defaults: UserDefaults = .standard) async -> [String] {
        let names = defaults.bool(forKey: contactsKey) ? await contactNames() : []
        return DictationCheck.vocabulary(own: defaults.string(forKey: ownKey) ?? "", names: names)
    }

    /// Asked for when the user turns the setting on, never while dictating.
    static func requestContacts() async -> Bool {
        #if canImport(Contacts)
        return (try? await CNContactStore().requestAccess(for: .contacts)) == true || contactsAllowed
        #else
        return false
        #endif
    }

    #if canImport(Contacts)
    private static var contactsAllowed: Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if #available(iOS 18.0, *), status == .limited { return true }
        return status == .authorized
    }
    #endif

    private static func contactNames() async -> [String] {
        #if canImport(Contacts)
        guard contactsAllowed else { return [] }
        return await Task.detached(priority: .userInitiated) {
            var names = [String](), seen = Set<String>()
            let request = CNContactFetchRequest(keysToFetch: [CNContactGivenNameKey as CNKeyDescriptor])
            try? CNContactStore().enumerateContacts(with: request) { contact, stop in
                if !contact.givenName.isEmpty, seen.insert(contact.givenName).inserted { names.append(contact.givenName) }
                if names.count >= DictationCheck.maxVocabulary { stop.pointee = true }
            }
            return names
        }.value
        #else
        return []
        #endif
    }
}
