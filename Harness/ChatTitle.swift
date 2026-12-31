import Foundation

/// A chat's title written by the chat model after its first reply.
///
/// The question is asked as one more user turn on the chat's own prompt, so
/// the model reuses everything it has already read and only reads this short
/// question and writes a few words. Anything that does not look like a title
/// is rejected and the tidied first message stays (`SavedTask.tidyTitle`).
public enum ChatTitle {
    /// The extra user turn. Short, so it costs a few dozen tokens to read.
    public static let ask = "Give this chat a short title of 2 to 6 words. Reply with only the title, no quotes."
    /// Enough for six words in any tokenizer we ship, and no more.
    public static let replyTokens = 20
    public static let maxCharacters = 60
    public static let maxWords = 8

    /// The title in a reply, or nil when the reply is not a usable title.
    public static func parse(_ reply: String) -> String? {
        var text = reply
        // The chat template can open `<think>` in the prompt, so the reply may
        // hold only the closing tag (seen on an iPhone 15 Pro with LFM3:
        // `Late Arrival Update</think>Late Arrival Update`).
        if text.contains("</think>") || text.contains("</thought>") {
            text = ToolCallText.afterThink(text)
        } else if text.contains("<think>") || text.contains("<thought>") {
            return nil   // still reasoning: no title
        }
        guard !text.contains("<tool_call>"), !text.contains("<function") else { return nil }
        // Any other markup left in the reply is not a title.
        guard text.range(of: #"</?[A-Za-z_][A-Za-z0-9_]*>"#, options: .regularExpression) == nil else { return nil }
        guard var line = text.split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty }) else { return nil }
        if line.hasPrefix("# ") { line = String(line.dropFirst(2)) }
        line = withoutTitleLabel(line)
        line = line.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’*_`#.:;, "))
        let words = line.split(whereSeparator: \.isWhitespace)
        guard line.count >= 2, line.count <= maxCharacters, !words.isEmpty, words.count <= maxWords else { return nil }
        guard line.contains(where: \.isLetter) else { return nil }
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    /// Drops a leading label such as `Title:`, `Chat_title:`, `**Chat title:**`
    /// or `Title -`: a few word characters ending in "title", then a colon, or
    /// a dash and a space. Small models write it in many spellings (seen on an iPhone XR:
    /// `Chat_title: "Hi there!"`).
    static func withoutTitleLabel(_ line: String) -> String {
        let pattern = #"^[*_`\s]*[A-Za-z _-]{0,12}title[*_`\s]*(?::|[-–—](?=\s))[*_`\s]*"#
        guard let range = line.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return line }
        return String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
    }

    /// Only the first exchange of a chat gets a model title: one user message
    /// and the reply. Later turns keep it.
    public static func isFirstExchange(userMessages: Int) -> Bool { userMessages == 1 }
}
