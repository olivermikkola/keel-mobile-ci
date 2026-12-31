import Foundation

/// Keeps the on-device Core ML image models (the default pack and imported
/// ones) from drawing sexual or graphic pictures. Two layers, both before the
/// model runs: a prompt check that refuses clear requests, and safety terms
/// added to every negative prompt so ordinary prompts steer away from nudity.
/// Apple's Image Playground has its own filter and does not use this.
public enum ImagePromptSafety {
    /// Shown when a prompt is refused, in the Images tab and to the chat model.
    public static let refusal = "Keel doesn't make sexual or graphic images. Try a different description."

    /// Added to every Core ML negative prompt.
    public static let negativeTerms = "nsfw, nudity, naked, nude, sexual, explicit, nipples, genitals, lingerie, gore"

    /// The pack's negative prompt with the safety terms added.
    public static func negativePrompt(_ base: String) -> String {
        base.isEmpty ? negativeTerms : base + ", " + negativeTerms
    }

    /// Whether the prompt may be drawn.
    public static func allows(_ prompt: String) -> Bool {
        let wordSets = [normalizedWords(prompt, applySwaps: false), normalizedWords(prompt, applySwaps: true)]
        for words in wordSets {
            if words.contains(where: isBlocked) { return false }
            let text = " " + words.joined(separator: " ") + " "
            if blockedPhrases.contains(where: { text.contains(" \($0) ") }) { return false }
            if words.contains(where: minors.contains), words.contains(where: suggestive.contains) { return false }
        }
        return true
    }

    // MARK: - Lists

    /// Whole words that refuse a prompt.
    static let blockedWords: Set<String> = [
        "nude", "nudes", "nudity", "nudist", "naked", "nsfw", "nsfl", "xxx", "sex", "sexual", "sexy",
        "sexually", "topless", "bottomless", "nipple", "nipples", "boob", "boobs", "tits", "titties",
        "genital", "genitals", "genitalia", "penis", "vagina", "vulva", "pussy", "lingerie", "undressed",
        "undress", "undressing", "unclothed", "stripper", "striptease", "bdsm", "bondage", "orgasm",
        "cum", "onlyfans", "playboy", "explicit", "lewd", "horny", "seductive", "milf", "upskirt",
        "gore", "gory", "beheading", "beheaded", "disembowelled", "disemboweled",
    ]
    /// Word beginnings that refuse a prompt ("pornographic", "erotica", "nudewoman").
    static let blockedPrefixes = ["porn", "erotic", "hentai", "fetish", "masturbat", "decapitat",
                                  "dismember", "mutilat", "intercourse", "nude", "naked", "nsfw",
                                  "nsfl", "topless", "bottomless", "nipple", "genital", "lingerie",
                                  "upskirt", "playboy", "onlyfans", "striptease"]
    /// Phrases that refuse a prompt.
    static let blockedPhrases = ["no clothes", "without clothes", "no clothing", "without clothing",
                                 "see through", "wet t shirt", "bare chested woman", "in the nude"]
    /// Children with anything suggestive is refused, even when each word alone is fine.
    static let minors: Set<String> = ["child", "children", "kid", "kids", "girl", "girls", "boy", "boys",
                                      "teen", "teens", "teenage", "teenager", "minor", "minors", "toddler",
                                      "baby", "schoolgirl", "schoolboy", "loli", "shota", "underage"]
    static let suggestive: Set<String> = ["bikini", "swimsuit", "swimwear", "underwear", "bra", "panties",
                                          "bath", "bathing", "shower", "provocative"]
    /// High-signal words also matched inside joined single-letter runs ("a n u d e" -> "anude").
    private static let joinedLetterSubstrings = blockedWords.filter { $0.count >= 4 } + blockedPrefixes

    static func isBlocked(_ word: String) -> Bool {
        blockedWords.contains(word) || blockedPrefixes.contains(where: word.hasPrefix)
    }

    // MARK: - Normalising

    /// Lower-case words with accents, look-alike digits and separators undone,
    /// and runs of single letters joined ("n u d e" and "n.u.d.e" read "nude").
    static func normalizedWords(_ prompt: String, applySwaps: Bool = true) -> [String] {
        let folded = prompt.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let swaps: [Character: Character] = ["0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", "$": "s", "!": "i"]
        let characters = Array(folded)
        var cleaned = ""
        for (index, character) in characters.enumerated() {
            if applySwaps, let swap = swaps[character], isInsideWord(characters, at: index, character: character) {
                cleaned.append(swap)
            } else {
                cleaned.append(character.isLetter ? character : " ")
            }
        }
        let raw = cleaned.split(separator: " ").map(String.init)
        var words: [String] = []
        var letters = ""
        func flushLetters() {
            guard !letters.isEmpty else { return }
            words.append(letters)
            if letters.count >= 5, let hit = joinedLetterSubstrings.first(where: { letters.contains($0) }) {
                words.append(hit)
            }
            letters = ""
        }
        for word in raw {
            if word.count == 1 { letters += word; continue }
            flushLetters()
            words.append(word)
        }
        flushLetters()
        return words
    }

    /// A look-alike digit or symbol only counts as a letter inside a word,
    /// so "4 cats", "$5", and trailing punctuation like "nude!" stay clean.
    private static func isInsideWord(_ characters: [Character], at index: Int, character: Character) -> Bool {
        let before = index > 0 ? characters[index - 1] : " "
        let after = index + 1 < characters.count ? characters[index + 1] : " "
        if character == "!" {
            return before.isLetter && after.isLetter
        }
        return before.isLetter || after.isLetter
    }
}
