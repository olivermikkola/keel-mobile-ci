import Foundation

/// One short answer for Siri and the Shortcuts app, given without opening
/// Keel. There is no conversation, no tools and no saved personal data: only
/// the question goes to the model.
public enum QuickAnswer {
    public static let maxQuestionCharacters = 4_000
    public static let replyTokens = 300
    /// The system gives a background action about 30 seconds in all.
    public static let timeLimit: TimeInterval = 24

    static let system = "You are Keel, a helpful assistant. Your answer may be read aloud: use plain sentences without lists, headings or symbols, at most three sentences unless the text you are given needs more. Answer in the language of the question. You have no internet, files or live data; if the question needs them, say so in one sentence."

    public enum Problem: Error, Equatable {
        case emptyQuestion, tooLong, noModel, tookTooLong, noAnswer

        public var message: String {
            switch self {
            case .emptyQuestion: return "Ask Keel a question first."
            case .tooLong: return "That is too long for a quick answer. Open Keel to work with longer text."
            case .noModel: return "This device has no built-in model Keel can use in the background. Use the Ask Keel action instead, which opens Keel."
            case .tookTooLong: return "The answer took too long. Use the Ask Keel action instead, which opens Keel."
            case .noAnswer: return "Keel got no answer this time. Try again, or open Keel."
            }
        }
    }

    public static func question(from raw: String) throws -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Problem.emptyQuestion }
        guard text.count <= maxQuestionCharacters else { throw Problem.tooLong }
        return text
    }

    /// The prompt in the form `ApplePrompt` splits back into its two parts.
    static func prompt(for question: String) -> String {
        ModelPrompt.render(family: .bonsai, system: system, messages: [(role: "user", text: question)])
    }

    /// The reply as plain text, without reasoning or Markdown marks.
    static func answer(from raw: String) throws -> String {
        let text = SpeechText.spoken(from: raw)
        guard !text.isEmpty else { throw Problem.noAnswer }
        return text
    }

    /// Answers with `write`, which gets the prompt and returns the model's raw
    /// text. Plain arithmetic is worked out exactly, with no model at all.
    public static func respond(to raw: String, modelAvailable: Bool, timeLimit: TimeInterval = timeLimit,
                               write: @escaping @Sendable (String) async throws -> String) async throws -> String {
        let question = try question(from: raw)
        if let result = QuickArithmetic.answer(question) { return result }
        guard modelAvailable else { throw Problem.noModel }
        let prompt = prompt(for: question)
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try answer(from: try await write(prompt)) }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeLimit * 1_000_000_000))
                throw Problem.tookTooLong
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw Problem.noAnswer }
            return first
        }
    }
}
