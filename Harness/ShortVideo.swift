import Foundation

/// On-device narration over a photo storyboard or one video attached to the chat.
public enum ShortVideoRequest {
    public static let tool = #"{"type":"function","function":{"name":"create_short_video","description":"Make a narrated MP4 from media in this chat. For an attached video, use one scenes block: clip: followed by its attachment clip reference, then say: followed by a short voiceover that fits the clip. This keeps the original footage and replaces its audio. For photos, use image: path and say: narration, optionally overlay: and motion: (none, slow_zoom, pan_left, pan_right). Separate photo scenes with blank lines. Optional voice is a downloaded voice such as af_heart. music (background) and aspect_ratio apply only to photos.","parameters":{"type":"object","properties":{"path":{"type":"string"},"scenes":{"type":"string"},"voice":{"type":"string"},"aspect_ratio":{"type":"string","enum":["9:16","1:1","16:9"]},"title":{"type":"string"},"music":{"type":"string","enum":["calm","dreamy","upbeat","playful","dramatic"]}},"required":["path","scenes"]}}}"#

    /// Default Kokoro-style English voice when the model omits `voice`.
    public static let defaultVoiceID = "af_heart"

    public static let maxScenes = 12
    public static let maxNarrationCharacters = 280
    public static let maxOverlayCharacters = 80
    public static let maxTitleCharacters = 80
    public static let maxScenesCharacters = 6_000
    /// Soft target for a short: keep clips short enough for Reels/TikTok-length output.
    public static let maxEstimatedSeconds: TimeInterval = 90
    public static let timeLimit: TimeInterval = 180
    public static let aspectRatios = ["9:16", "1:1", "16:9"]
    public static let defaultAspectRatio = "9:16"
    public static let motions = ["none", "slow_zoom", "pan_left", "pan_right"]
    /// Rough spoken pace used only to size the timeline before real TTS timing exists.
    public static let charactersPerSecond: Double = 14

    public enum AspectRatio: String, Codable, Equatable, Sendable, CaseIterable {
        case vertical = "9:16"
        case square = "1:1"
        case landscape = "16:9"

        public var pixelSize: (width: Int, height: Int) {
            switch self {
            case .vertical: return (1080, 1920)
            case .square: return (1080, 1080)
            case .landscape: return (1920, 1080)
            }
        }
    }

    public enum Motion: String, Codable, Equatable, Sendable, CaseIterable {
        case none, slowZoom = "slow_zoom", panLeft = "pan_left", panRight = "pan_right"
    }

    /// On-device neural voice id (Kokoro-style), e.g. `af_heart`.
    public struct Voice: Equatable, Sendable {
        public let id: String

        public init(id: String) {
            self.id = id
        }

        public var label: String { id }
    }

    public struct Scene: Equatable, Sendable {
        public let imagePath: String
        public let narration: String
        public let overlay: String?
        public let motion: Motion

        public init(imagePath: String, narration: String, overlay: String? = nil, motion: Motion = .none) {
            self.imagePath = imagePath
            self.narration = narration
            self.overlay = overlay
            self.motion = motion
        }

        public var isMovie: Bool { SharedInbox.isMovieFilename(imagePath) }

        public var estimatedSeconds: TimeInterval {
            let spoken = max(narration.count, 1)
            return max(1.5, Double(spoken) / ShortVideoRequest.charactersPerSecond)
        }
    }

    public struct Arguments: Equatable, Sendable {
        public let path: String
        public let scenes: [Scene]
        public let voice: Voice
        public let aspectRatio: AspectRatio
        public let title: String?
        /// Background music Keel composes; nil is none.
        public let music: MusicSketch.Mood?

        public init(path: String, scenes: [Scene], voice: Voice, aspectRatio: AspectRatio, title: String?,
                    music: MusicSketch.Mood? = nil) {
            self.path = path
            self.scenes = scenes
            self.voice = voice
            self.aspectRatio = aspectRatio
            self.title = title
            self.music = music
        }

        public var estimatedSeconds: TimeInterval {
            scenes.reduce(0) { $0 + $1.estimatedSeconds }
        }
    }

    /// Pure timeline the iOS renderer consumes. No AVFoundation here so Linux
    /// harness tests can assert the plan without a phone.
    public struct RenderPlan: Equatable, Sendable {
        public struct Clip: Equatable, Sendable {
            public let imagePath: String
            public let narration: String
            public let overlay: String?
            public let motion: Motion
            public let duration: TimeInterval
            public let start: TimeInterval

            public init(imagePath: String, narration: String, overlay: String?, motion: Motion,
                        duration: TimeInterval, start: TimeInterval) {
                self.imagePath = imagePath
                self.narration = narration
                self.overlay = overlay
                self.motion = motion
                self.duration = duration
                self.start = start
            }
        }

        public let path: String
        public let title: String?
        public let voice: Voice
        public let aspectRatio: AspectRatio
        public let width: Int
        public let height: Int
        public let clips: [Clip]
        public let totalSeconds: TimeInterval

        public init(path: String, title: String?, voice: Voice, aspectRatio: AspectRatio, clips: [Clip],
                    sourceSize: (width: Int, height: Int)? = nil) {
            self.path = path
            self.title = title
            self.voice = voice
            self.aspectRatio = aspectRatio
            let size = sourceSize ?? aspectRatio.pixelSize
            self.width = size.width
            self.height = size.height
            self.clips = clips
            self.totalSeconds = clips.last.map { $0.start + $0.duration } ?? 0
        }

        public init(from arguments: Arguments) {
            self.path = arguments.path
            self.title = arguments.title
            self.voice = arguments.voice
            self.aspectRatio = arguments.aspectRatio
            let size = arguments.aspectRatio.pixelSize
            self.width = size.width
            self.height = size.height
            var cursor: TimeInterval = 0
            var built: [Clip] = []
            for scene in arguments.scenes {
                let duration = scene.estimatedSeconds
                built.append(Clip(
                    imagePath: scene.imagePath,
                    narration: scene.narration,
                    overlay: scene.overlay,
                    motion: scene.motion,
                    duration: duration,
                    start: cursor
                ))
                cursor += duration
            }
            self.clips = built
            self.totalSeconds = cursor
        }
    }

    public enum Problem: LocalizedError, Equatable {
        case arguments, path, scenes, sceneCount, narration, overlay, motion, imagePath, aspect, voice, title, duration, music
        case missingImage(String), moviePath, movieStoryboard
        case engineUnavailable(String), memory, busy, slow

        public var errorDescription: String? {
            switch self {
            case .arguments: return "Expected path, scenes, and optional voice, aspect_ratio, title and music."
            case .path: return "path must be a new .mp4 file name, such as short.mp4."
            case .scenes: return "scenes must list 1 to \(ShortVideoRequest.maxScenes) photo scenes with image: and say: lines, or one video with clip: and say: lines."
            case .sceneCount: return "Use 1 to \(ShortVideoRequest.maxScenes) scenes."
            case .narration: return "Each say: line must be 1 to \(ShortVideoRequest.maxNarrationCharacters) characters."
            case .overlay: return "Each overlay: line must be at most \(ShortVideoRequest.maxOverlayCharacters) characters."
            case .motion: return "motion is none, slow_zoom, pan_left or pan_right."
            case .imagePath: return "Use image: with an attached or generated picture. For attached footage, use clip: with the attachment’s clip reference and a say: line for the voiceover."
            case .moviePath: return "Use the clip reference from the attached video on the clip: line."
            case .movieStoryboard: return "Use one clip: and one say: line for an attached video. The footage keeps its framing and replaces the original audio."
            case .aspect: return "aspect_ratio is 9:16, 1:1 or 16:9."
            case .voice: return "voice is an on-device neural voice id such as af_heart."
            case .title: return "title must be at most \(ShortVideoRequest.maxTitleCharacters) characters."
            case .music: return "music is \(MusicSketch.Mood.allCases.map(\.rawValue).joined(separator: ", ")), and only for photo scenes. Leave it out for no music."
            case .duration: return "This storyboard would run longer than \(Int(ShortVideoRequest.maxEstimatedSeconds)) seconds. Use fewer or shorter scenes."
            case .missingImage(let names): return "These storyboard images are not in this chat yet: \(names). Attach the photos or generate them first, then use those file names."
            case .engineUnavailable(let name): return "The on-device voice '\(name)' is not downloaded on this phone. Pick a downloaded voice, or install the narration pack from Models."
            case .memory: return "This device does not have the memory to synthesise narration on the phone right now."
            case .busy: return "Another model is still loaded. Try again after this step."
            case .slow: return "Making the video took longer than \(Int(ShortVideoRequest.timeLimit)) seconds and was stopped. Nothing was saved."
            }
        }
    }

    /// Checks a call. `availableVoices` is the set of on-device voice ids the
    /// app has downloaded; empty means any well-formed id is accepted (harness
    /// tests). The tool is only offered once a neural pack is installed.
    public static func arguments(
        _ raw: [String: String],
        availableVoices: Set<String> = [],
        defaultVoice: Voice = Voice(id: ShortVideoRequest.defaultVoiceID)
    ) throws -> Arguments {
        guard Set(raw.keys).isSubset(of: ["path", "scenes", "voice", "aspect_ratio", "title", "music"]),
              raw["path"] != nil, raw["scenes"] != nil else { throw Problem.arguments }

        let path = RepositoryCall.normalizedPath(raw["path"]!)
        guard isOutputPath(path) else { throw Problem.path }

        let scenes = try parseScenes(raw["scenes"]!)
        guard (1...maxScenes).contains(scenes.count) else { throw Problem.sceneCount }

        if scenes.contains(where: \.isMovie) {
            guard scenes.count == 1, scenes[0].overlay == nil, scenes[0].motion == .none else {
                throw Problem.movieStoryboard
            }
        }

        var aspect = AspectRatio.vertical
        if let text = raw["aspect_ratio"]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            guard let parsed = AspectRatio(rawValue: text) else { throw Problem.aspect }
            aspect = parsed
        }

        var voice = defaultVoice
        if let text = raw["voice"]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            voice = try parseVoice(text)
        }
        if !availableVoices.isEmpty, !availableVoices.contains(voice.id) {
            throw Problem.engineUnavailable(voice.id)
        }

        var title: String?
        if let text = raw["title"]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            guard text.count <= maxTitleCharacters else { throw Problem.title }
            title = text
        }

        var music: MusicSketch.Mood?
        if let text = raw["music"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !text.isEmpty, text != "none" {
            // An attached clip keeps its own picture and gets only the voice.
            guard let mood = MusicSketch.Mood(rawValue: text), !scenes.contains(where: \.isMovie) else { throw Problem.music }
            music = mood
        }

        let args = Arguments(path: path, scenes: scenes, voice: voice, aspectRatio: aspect, title: title, music: music)
        guard args.estimatedSeconds <= maxEstimatedSeconds else { throw Problem.duration }
        return args
    }

    public static func plan(_ arguments: Arguments) -> RenderPlan {
        RenderPlan(from: arguments)
    }

    /// Whether a neural TTS pack fits alone after the chat model is unloaded.
    public static func neuralFits(modelBytes: UInt64, workingBytes: UInt64 = 400_000_000, physicalMemoryBytes: UInt64) -> Bool {
        modelBytes + workingBytes <= DeviceMemoryGate.estimatedAppBudgetBytes(physicalMemoryBytes: physicalMemoryBytes)
    }

    public static func result(_ arguments: Arguments, seconds: Double, engineLabel: String? = nil) -> String {
        let plan = plan(arguments)
        let voice = engineLabel ?? arguments.voice.label
        let titleBit = arguments.title.map { " \"\($0)\"" } ?? ""
        return "Saved \(arguments.path)\(titleBit) (\(plan.width)×\(plan.height), \(arguments.scenes.count) scenes, ~\(Int(plan.totalSeconds.rounded())) s audio, \(voice)) in \(Int(seconds.rounded())) s. The user can open and share it."
    }

    // MARK: - Parsing

    static func isOutputPath(_ path: String) -> Bool {
        let trimmed = RepositoryCall.normalizedPath(path)
        guard trimmed.lowercased().hasSuffix(".mp4"), trimmed.count > 4, trimmed.count <= 120,
              !trimmed.hasPrefix("/"),
              !trimmed.split(separator: "/").contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }),
              !trimmed.contains("\\") else { return false }
        return true
    }

    static func isImagePath(_ path: String) -> Bool {
        let trimmed = RepositoryCall.normalizedPath(path)
        guard !trimmed.isEmpty, trimmed.count <= 160, !trimmed.hasPrefix("/"),
              !trimmed.split(separator: "/").contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }),
              !trimmed.contains("\\") else { return false }
        let lower = trimmed.lowercased()
        return [".png", ".jpg", ".jpeg", ".heic", ".webp"].contains { lower.hasSuffix($0) }
    }

    static func parseVoice(_ raw: String) throws -> Voice {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        // Refuse cloud / system-speech aliases outright — this tool is local neural only.
        let rejected = ["system", "avspeech", "siri", "elevenlabs", "eleven", "cloud"]
        if rejected.contains(lower) { throw Problem.voice }
        // `neural`, `kokoro`, or a bare / prefixed voice id.
        if lower == "neural" || lower == "kokoro" || lower == "on-device" || lower == "local" {
            return Voice(id: defaultVoiceID)
        }
        var id = text
        if let colon = text.firstIndex(of: ":") {
            let head = String(text[..<colon]).lowercased()
            let tail = String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard ["neural", "kokoro"].contains(head), !tail.isEmpty, tail.count <= 64 else { throw Problem.voice }
            id = tail
        }
        guard id.range(of: #"^[A-Za-z][A-Za-z0-9_]{1,31}$"#, options: .regularExpression) != nil else {
            throw Problem.voice
        }
        return Voice(id: id)
    }

    static func parseScenes(_ raw: String) throws -> [Scene] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxScenesCharacters else { throw Problem.scenes }
        if trimmed.hasPrefix("[") {
            return try parseJSONScenes(trimmed)
        }
        return try parseBlockScenes(trimmed)
    }

    /// Small-model friendly block:
    ///
    ///     image: lighthouse.png
    ///     say: Still standing through the storm.
    ///     overlay: STILL STANDING
    ///     motion: slow_zoom
    ///
    ///     image: waves.jpg
    ///     say: The sea keeps coming.
    private static func parseBlockScenes(_ raw: String) throws -> [Scene] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let chunks = normalized.components(separatedBy: "\n\n").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        guard !chunks.isEmpty else { throw Problem.scenes }

        var scenes: [Scene] = []
        for chunk in chunks {
            var image: String?
            var clip: String?
            var say: String?
            var overlay: String?
            var motion = Motion.none
            for line in chunk.components(separatedBy: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { continue }
                if let (matched, value) = labelledField(trimmed, ["image", "photo", "picture"]) {
                    guard matched else { throw Problem.imagePath }
                    image = value
                } else if let (matched, value) = labelledField(trimmed, ["clip"]) {
                    guard matched else { throw Problem.moviePath }
                    clip = value
                } else if let (matched, value) = labelledField(trimmed, ["say", "narration", "line", "text"]) {
                    guard matched else { throw Problem.narration }
                    say = value
                } else if let (matched, value) = labelledField(trimmed, ["overlay", "caption", "title"]) {
                    guard matched else { throw Problem.overlay }
                    overlay = value
                } else if let (matched, value) = labelledField(trimmed, ["motion", "camera", "kenburns"]) {
                    guard matched, let parsed = Motion(rawValue: value.lowercased()) else { throw Problem.motion }
                    motion = parsed
                } else {
                    throw Problem.scenes
                }
            }
            scenes.append(try makeScene(image: image, clip: clip, say: say, overlay: overlay, motion: motion))
        }
        return scenes
    }

    private static func parseJSONScenes(_ raw: String) throws -> [Scene] {
        guard let data = raw.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !root.isEmpty else { throw Problem.scenes }
        var scenes: [Scene] = []
        for item in root {
            let image = stringValue(item["image"] ?? item["photo"] ?? item["picture"])
            let clip = stringValue(item["clip"])
            let say = stringValue(item["say"] ?? item["narration"] ?? item["text"] ?? item["line"])
            let overlay = stringValue(item["overlay"] ?? item["caption"] ?? item["title"])
            var motion = Motion.none
            if let rawMotion = stringValue(item["motion"] ?? item["camera"]) {
                guard let parsed = Motion(rawValue: rawMotion.lowercased()) else { throw Problem.motion }
                motion = parsed
            }
            scenes.append(try makeScene(image: image, clip: clip, say: say, overlay: overlay, motion: motion))
        }
        return scenes
    }

    private static func makeScene(image: String?, clip: String?, say: String?, overlay: String?, motion: Motion) throws -> Scene {
        let path: String
        if let clip {
            guard image == nil, SharedInbox.isMovieFilename(clip),
                  clip.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9_.-]{1,119}$"#, options: .regularExpression) != nil else {
                throw Problem.moviePath
            }
            path = clip
        } else {
            guard let image, isImagePath(image) else { throw Problem.imagePath }
            path = RepositoryCall.normalizedPath(image)
        }
        let narration = (say ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !narration.isEmpty, narration.count <= maxNarrationCharacters else { throw Problem.narration }
        var cleanedOverlay: String?
        if let overlay, !overlay.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let text = overlay.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count <= maxOverlayCharacters else { throw Problem.overlay }
            cleanedOverlay = text
        }
        return Scene(imagePath: path, narration: narration, overlay: cleanedOverlay, motion: motion)
    }

    /// Returns `(true, value)` when the line uses one of `labels` with a non-empty
    /// value, `(false, "")` when the label matches but the value is blank, and
    /// `nil` when the line is a different field.
    private static func labelledField(_ line: String, _ labels: [String]) -> (Bool, String)? {
        let pattern = #"^(?:\#(labels.joined(separator: "|")))\s*:\s*(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return nil }
        let value = String(line[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? (false, "") : (true, value)
    }

    private static func stringValue(_ any: Any?) -> String? {
        switch any {
        case let text as String:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let number as NSNumber:
            return number.stringValue
        default:
            return nil
        }
    }
}
