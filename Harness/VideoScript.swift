import Foundation

/// The Videos screen's script: the user picks photos and says what the video
/// is about; the chat model writes one spoken line per photo, in order, and
/// the narration voice reads them. The model never needs to see the photos,
/// so text-only models (Bonsai) can do it.
public enum VideoScript {
    /// Photos one video takes from the Videos screen.
    public static let maxPhotos = 6
    public static let maxDescriptionCharacters = 600
    /// One photo's note for the model: what the phone found in it.
    public static let maxNoteCharacters = 220

    /// A note from what the phone's Vision framework found in a photo: the
    /// animals in it, its strongest labels and the text in it. Empty when it
    /// found nothing. Animals come first: Apple's scene labels often name only
    /// the room around a pet (a real phone video of a dog became a furniture
    /// ad because the notes said "furniture, wood, sofa").
    public static func note(animals: [String] = [], labels: [String], text: String) -> String {
        var seen = Set<String>()
        let kinds = (animals + labels.prefix(3)).map { $0.replacingOccurrences(of: "_", with: " ").lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var parts: [String] = []
        if !kinds.isEmpty { parts.append(kinds.joined(separator: ", ")) }
        if !words.isEmpty { parts.append("text: \"\(String(words.prefix(160)))\"") }
        return parts.joined(separator: "; ")
    }

    /// Longer generated lines trigger a retry so the voice never stops mid-sentence.
    public static let maxWordsPerLine = 24
    /// Reply room for the model: about 40 tokens a line, plus slack.
    public static func replyTokens(photoCount: Int) -> Int { 64 + 48 * max(1, photoCount) }

    public struct Line: Codable, Equatable, Sendable {
        public let narration: String
        public let caption: String?
        public init(narration: String, caption: String? = nil) {
            self.narration = narration
            self.caption = caption
        }
    }

    public enum Problem: LocalizedError, Equatable {
        case noPhotos, tooManyPhotos, description, script
        public var errorDescription: String? {
            switch self {
            case .noPhotos: return "Pick at least one photo."
            case .tooManyPhotos: return "Pick up to \(VideoScript.maxPhotos) photos."
            case .description: return "Say in a sentence what the video is about (up to \(VideoScript.maxDescriptionCharacters) characters)."
            case .script: return "Keel couldn’t write a short line for each photo using just your details. Add more context or use My script."
            }
        }
    }

    /// What the model reads. `previous` and `change` are set when the user
    /// asks for a change to a video already made.
    public static func prompt(description: String, photoCount: Int, photoNotes: [String] = [], previous: [Line] = [],
                              change: String? = nil, preset: StudioPreset? = nil) throws -> (system: String, user: String) {
        guard photoCount > 0 else { throw Problem.noPhotos }
        guard photoCount <= maxPhotos else { throw Problem.tooManyPhotos }
        let about = description.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !about.isEmpty, about.count <= maxDescriptionCharacters else { throw Problem.description }
        var system = """
        You write the voice-over for a short vertical video made from \(photoCount) photo\(photoCount == 1 ? "" : "s") shown in order.
        The user's sentence says what the video is about: that is its subject and its tone. Every line is about that subject. If the sentence names someone (a person, a pet), say the name.
        Match the tone the user asks for: funny if they say funny, warm if warm, a sales pitch only if they are selling something.
        The photo notes are rough guesses from the phone and often list only the background (furniture, walls, objects). Use a note only when it fits the subject; never make a line about the background.
        Write exactly \(photoCount) line\(photoCount == 1 ? "" : "s"), numbered 1 to \(photoCount), one per photo, that together tell one short story: line 1 is a hook that makes people keep watching, the middle lines each add something new, and the last line closes it off.
        Each line is one spoken sentence of at most 14 words, in plain, everyday words.
        Write every line in your own words: never copy the notes or the user's sentence word for word (names are fine). Never invent facts. Narrate the story directly. Never start with "I see" or describe a photo. Never guess a speed, time or dial reading.
        Start every line with different words: no two lines may begin the same way.
        Never use buzzwords like "unlock", "revolutionize", "seamless", "the future of".

        """
        // A preset's tone and line jobs go before the format: small models
        // follow the last instruction they read, and dropped the caption
        // when the preset came after it.
        if let guide = preset?.guide(lineCount: photoCount), !guide.isEmpty { system += guide + "\n" }
        system += """
        End every line with | and an on-screen caption of 1 to 3 words. The caption is a noun phrase, never a sentence.
        Write nothing else: no title, no notes, no emoji. Each line looks like this:
        1. <one spoken sentence> | <CAPTION>
        """
        var user = "The video is about: \(about)"
        let notes = photoNotes.prefix(photoCount).enumerated().compactMap { index, note -> String? in
            let text = note.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return text.isEmpty ? nil : "Photo \(index + 1): \(String(text.prefix(maxNoteCharacters)))"
        }
        if !notes.isEmpty { user += "\n\nWhat the photos show:\n" + notes.joined(separator: "\n") }
        if !previous.isEmpty {
            user += "\n\nThe lines so far:\n" + previous.enumerated().map { index, line in
                "\(index + 1). \(line.narration)" + (line.caption.map { " | \($0)" } ?? "")
            }.joined(separator: "\n")
        }
        if let change = change?.split(whereSeparator: \.isWhitespace).joined(separator: " "), !change.isEmpty {
            user += "\n\nChange: \(String(change.prefix(maxDescriptionCharacters)))\nWrite all \(photoCount) lines again with this change."
        }
        return (system, user)
    }

    public enum ScriptIssue: LocalizedError {
        case count(Int), section(Int), length(Int), tooLong
        public var errorDescription: String? {
            switch self {
            case .count(let n): return "Give each photo one line of narration (\(n) total)."
            case .section(let n): return "Use [Photo \(n)] followed by one quoted voiceover. Leave directions outside the quotes."
            case .length(let n): return "Shorten photo \(n) to 280 characters of speech and 80 for the optional headline."
            case .tooLong: return "Shorten the script to about 90 seconds or less."
            }
        }
    }

    /// Keep a supplied script outside model generation. Only quoted speech
    /// in a storyboard is voiced. Camera directions and timing are notes.
    public static func supplied(_ text: String, photoCount: Int) throws -> [Line] {
        guard photoCount > 0 else { throw Problem.noPhotos }
        guard photoCount <= maxPhotos else { throw Problem.tooManyPhotos }
        guard text.utf8.count <= 24_000 else { throw ScriptIssue.tooLong }
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var rows: [String]
        if source.lowercased().hasPrefix("[photo") {
            let blocks = source.dropFirst().components(separatedBy: "[")
            guard blocks.count == photoCount else { throw ScriptIssue.count(photoCount) }
            rows = try blocks.enumerated().map { index, block in
                let header = block.prefix { $0 != "]" }.lowercased()
                let parts = header.split { !$0.isLetter && !$0.isNumber }
                let body = block.dropFirst(header.count).dropFirst()
                let quoted = String(body).components(separatedBy: CharacterSet(charactersIn: "\"“”"))
                guard parts.count >= 2, parts[0] == "photo", Int(parts[1]) == index + 1,
                      quoted.count == 3, !quoted[1].isEmpty, quoted[1].contains("|") == false else {
                    throw ScriptIssue.section(index + 1)
                }
                return quoted[1]
            }
        } else {
            rows = source.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }
        guard rows.count == photoCount else { throw ScriptIssue.count(photoCount) }
        let lines: [Line] = try rows.enumerated().map { i, row in
            let values = row.components(separatedBy: "|").map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            guard !values[0].isEmpty, values.count <= 2 else { throw ScriptIssue.count(photoCount) }
            let title = values.count > 1 ? values[1] : ""
            guard values[0].count <= ShortVideoRequest.maxNarrationCharacters,
                  title.count <= ShortVideoRequest.maxOverlayCharacters else { throw ScriptIssue.length(i + 1) }
            return Line(narration: values[0], caption: title.isEmpty ? nil : title)
        }
        let seconds = lines.reduce(0.0) { $0 + max(1.5, Double($1.narration.count) / ShortVideoRequest.charactersPerSecond) }
        guard seconds <= ShortVideoRequest.maxEstimatedSeconds else { throw ScriptIssue.tooLong }
        return lines
    }

    /// Reads the model's numbered lines. Thinking, blank lines and other text
    /// are skipped; each number keeps its first line. Fails unless every photo
    /// has a line.
    public static func parse(_ text: String, photoCount: Int, brief: String? = nil) throws -> [Line] {
        guard photoCount > 0 else { throw Problem.script }
        var body = text
        if body.contains("</think>") || body.contains("</thought>") {
            body = ToolCallText.afterThink(body)
        }
        var found: [Int: Line] = [:]
        for raw in body.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            line = line.trimmingCharacters(in: CharacterSet(charactersIn: "*-#> "))
            let digits = line.prefix { $0.isNumber }
            guard let number = Int(digits), (1...photoCount).contains(number), found[number] == nil else { continue }
            var rest = line.dropFirst(digits.count)
            guard let mark = rest.first, ".):".contains(mark) else { continue }
            rest = rest.dropFirst()
            let parts = rest.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            // A one-word label before the line ("Test: …") is not narration.
            var said = parts.first ?? ""
            if let colon = said.firstIndex(of: ":"), !said[..<colon].contains(" "), said[..<colon].count <= 12 {
                said = String(said[said.index(after: colon)...])
            }
            var spoken = cleaned(said)
            if spoken.lowercased().hasPrefix("i see ") {
                let story = spoken.dropFirst(6)
                spoken = story.prefix(1).uppercased() + story.dropFirst()
            }
            guard !spoken.isEmpty, spoken.split(separator: " ").count <= maxWordsPerLine,
                  spoken.count <= ShortVideoRequest.maxNarrationCharacters else { continue }
            let caption = parts.count > 1 ? cleaned(parts[1]) : ""
            if let brief {
                let allowed = Set(brief.split { !$0.isNumber })
                guard (spoken + " " + caption).split(whereSeparator: { !$0.isNumber }).allSatisfy(allowed.contains) else { continue }
            }
            let dangling = ["a", "an", "the", "of", "into", "in", "to", "through", "and", "for", "with", "on", "at"]
            let last = caption.lowercased().split(separator: " ").last.map(String.init) ?? ""
            let usable = !caption.isEmpty && caption.count <= ShortVideoRequest.maxOverlayCharacters && !dangling.contains(last)
            found[number] = Line(narration: spoken, caption: usable ? caption : nil)
        }
        let lines = (1...max(1, photoCount)).compactMap { found[$0] }
        guard lines.count == photoCount else { throw Problem.script }
        return withoutSharedOpener(lines)
    }

    /// Small models sometimes start every line with the same words ("We
    /// built, …" on a real phone video). The voice reads identical words
    /// identically, so every scene opened with the same sound. Lines after the
    /// first lose an opener all of them share.
    static func withoutSharedOpener(_ lines: [Line]) -> [Line] {
        guard lines.count >= 3 else { return lines }
        func words(_ text: String) -> [Substring] { text.split(separator: " ") }
        func plain(_ word: Substring) -> String { word.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        let first = words(lines[0].narration)
        var shared = 0
        while shared < min(3, first.count - 1),
              lines.allSatisfy({ let w = words($0.narration); return w.count > shared + 1 && plain(w[shared]) == plain(first[shared]) }) {
            shared += 1
        }
        guard shared >= 2 || (shared == 1 && first[0].hasSuffix(",")) else { return lines }
        return [lines[0]] + lines.dropFirst().map { line in
            let rest = words(line.narration).dropFirst(shared).joined(separator: " ")
                .trimmingCharacters(in: CharacterSet(charactersIn: ",;: "))
            return Line(narration: rest.prefix(1).uppercased() + rest.dropFirst(), caption: line.caption)
        }
    }

    /// The storyboard for the renderer: photos in the user's order, gentle
    /// motions taking turns so the video does not feel static.
    public static func arguments(lines: [Line], photoNames: [String], voice: String, aspect: ShortVideoRequest.AspectRatio = .vertical,
                                 title: String? = nil) -> ShortVideoRequest.Arguments {
        let motions: [ShortVideoRequest.Motion] = [.slowZoom, .panLeft, .panRight]
        let scenes = zip(lines, photoNames).enumerated().map { index, pair in
            ShortVideoRequest.Scene(imagePath: pair.1, narration: pair.0.narration, overlay: pair.0.caption,
                                    motion: motions[index % motions.count])
        }
        return ShortVideoRequest.Arguments(path: "video.mp4", scenes: scenes, voice: .init(id: voice), aspectRatio: aspect, title: title)
    }

    private static func cleaned(_ text: some StringProtocol) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”*_ ").union(.whitespaces))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
