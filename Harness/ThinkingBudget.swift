import Foundation

/// Caps how long a model may think in one step, then makes it act.
///
/// With Thinking on, the prompt ends inside `<think>`. On 2026-12-17 LFM3
/// 1.7B thought for about 3 minutes and 20 seconds before its first image
/// call: it copied all 14 prompts into its thought and argued about
/// batching. Its plan was settled long before that. Once a thought passes
/// `tokens` without closing, the step is stopped, the thought is closed with
/// `</think>`, and the model goes on from there: it keeps what it thought and
/// has to write the answer or the call now.
///
/// Feed every streamed piece of a thinking step in order.
public struct ThinkingBudget: Equatable, Sendable {
    public let tokens: Int
    public private(set) var pieces = 0
    public private(set) var characters = 0
    /// True once the model closed its own thought. It is never cut after that.
    public private(set) var closed = false

    static let closeTags = ["</think>", "</thought>"]
    /// Appended to a cut thought, as the chat templates write a finished one.
    public static let closeTag = "</think>"

    public init(tokens: Int) {
        self.tokens = max(1, tokens)
    }

    /// Tokens written so far. A runtime usually sends one piece per token, but
    /// some send several at once; about 4 characters per token covers those.
    public var estimatedTokens: Int { max(pieces, (characters + 3) / 4) }

    /// Adds the next piece. `output` is everything written this step, including
    /// this piece. Returns true when the thought should be cut now.
    public mutating func feed(_ piece: String, output: String) -> Bool {
        guard !closed else { return false }
        pieces += 1
        characters += piece.count
        if Self.closeTags.contains(where: { output.contains($0) }) {
            closed = true
            return false
        }
        return estimatedTokens >= tokens
    }

    /// The cut thought, closed. A tag cut in half (`</thi`) is dropped first,
    /// so the model never sees a broken tag.
    public static func closing(_ thought: String) -> String {
        var text = Substring(thought)
        if let open = text.lastIndex(of: "<"), !text[open...].contains(">") {
            text = text[..<open]
        }
        let trimmed = String(text).trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty ? "" : trimmed + "\n") + closeTag + "\n\n"
    }
}
