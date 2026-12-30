import Foundation

/// The longest message a person can send, by the model's context.
///
/// The limit was a flat 16,384 bytes, which is the 16K context's number of
/// tokens. A pasted 16,610-byte web page is about 5,000 tokens, but it was
/// refused in an empty chat with "This conversation exceeds the model's
/// context" (iPhone, 2026-12-26). This is only the early check: the runtime
/// still counts the real tokens of the whole prompt.
public enum MessageLimit {
    /// Two bytes for each token of context: code and Finnish measured 3.3-3.5
    /// bytes a token, so a message at the limit takes about 60% of the window
    /// and leaves room for the instructions and a reply. Never below the old limit.
    public static func bytes(contextSize: UInt32) -> Int {
        max(16_384, Int(contextSize) * 2)
    }

    /// Says what to do. "Start a new chat" does not help when the message itself is too long.
    public static func refusal(contextSize: UInt32) -> String {
        "This message is too long for the model to read at once (the limit is about \(bytes(contextSize: contextSize) / 1_000) KB). Shorten it or send only the part that matters."
    }
}
