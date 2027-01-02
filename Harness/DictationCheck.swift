import Foundation

/// Finds the words speech recognition was unsure of, so the user can fix them
/// before sending. A small model takes a misheard word as written ("carrot
/// soap"), and a note that the message was dictated did not help: LFM3 1.7B
/// answered 20 of 30 such messages rightly without it and 21 with it, Bonsai 2
/// 4B 14 and 14 (2026-12-26).
public enum DictationCheck {
    /// One recognised word, as the recogniser rated it.
    public struct Heard: Equatable, Sendable {
        public let word: String
        /// 0 to 1; 0 means that the recogniser gave no rating.
        public let confidence: Float
        public let alternatives: [String]
        public init(word: String, confidence: Float, alternatives: [String]) {
            self.word = word; self.confidence = confidence; self.alternatives = alternatives
        }
    }

    public struct Doubt: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let word: String
        public let alternatives: [String]
        /// Which one it is when the word is there more than once, counted from the end.
        public var fromEnd: Int
        public init(id: UUID = UUID(), word: String, alternatives: [String], fromEnd: Int) {
            self.id = id; self.word = word; self.alternatives = alternatives; self.fromEnd = fromEnd
        }
    }

    /// Below this a word is worth a look. Not measured on a phone yet.
    public static let doubtBelow: Float = 0.5
    /// More than a few would be work, not help.
    public static let maxDoubts = 3
    static let maxAlternatives = 4

    /// The least certain words, in the order they were said.
    public static func doubts(in heard: [Heard]) -> [Doubt] {
        let unsure = heard.indices
            .filter { heard[$0].confidence > 0 && heard[$0].confidence < doubtBelow && heard[$0].word.contains(where: \.isLetter) }
            .sorted { heard[$0].confidence < heard[$1].confidence }
            .prefix(maxDoubts).sorted()
        return unsure.map { index in
            let word = heard[index].word
            var seen: Set<String> = [word.lowercased()]
            let others = heard[index].alternatives.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            return Doubt(word: word, alternatives: Array(others.prefix(maxAlternatives)),
                         fromEnd: heard[(index + 1)...].filter { $0.word == word }.count)
        }
    }

    /// Where the doubtful word is in the text now; nil once it was changed or removed.
    public static func range(of doubt: Doubt, in text: String) -> Range<String.Index>? {
        var found = [Range<String.Index>](), from = text.startIndex
        while let match = text.range(of: doubt.word, range: from..<text.endIndex) {
            let before = match.lowerBound == text.startIndex ? nil : text[text.index(before: match.lowerBound)]
            let after = match.upperBound == text.endIndex ? nil : text[match.upperBound]
            if [before, after].allSatisfy({ $0.map { !$0.isLetter && !$0.isNumber } ?? true }) { found.append(match) }
            from = match.upperBound
        }
        let index = found.count - 1 - doubt.fromEnd
        return found.indices.contains(index) ? found[index] : nil
    }

    /// Puts `replacement` in place of the word. The other doubts still point at their own words.
    public static func replace(_ doubt: Doubt, with replacement: String, in text: inout String, doubts: inout [Doubt]) {
        doubts.removeAll { $0.id == doubt.id }
        guard let range = range(of: doubt, in: text) else { return }
        text.replaceSubrange(range, with: replacement)
        for index in doubts.indices where doubts[index].word == doubt.word && doubts[index].fromEnd > doubt.fromEnd {
            doubts[index].fromEnd -= 1
        }
    }

    /// Names speech recognition would not expect in a normal sentence.
    static let builtIn = ["Keel", "LFM3", "Bonsai", "MiniCPM", "HTML", "CSS", "JavaScript", "Python", "SQLite", "GitHub", "Codex", "ChatGPT", "Claude"]
    /// Apple advises to keep the list under 100.
    public static let maxVocabulary = 100

    /// The user's own words first, then Keel's, then names from Contacts.
    public static func vocabulary(own: String, names: [String] = []) -> [String] {
        let typed = own.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }
        var seen = Set<String>()
        return Array((typed + builtIn + names).filter { !$0.isEmpty && $0.count <= 60 && seen.insert($0.lowercased()).inserted }.prefix(maxVocabulary))
    }
}
