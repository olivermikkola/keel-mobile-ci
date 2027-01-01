import Foundation

/// How many tokens one agent step may write, and what happens at the limit.
///
/// LocalChat and the Linux agent eval (`tools/harness-eval/agent`) both run
/// their steps through this type, so the eval hits the caps exactly where the
/// phone does. Before it existed the eval had its own copy of the limits and
/// none of the rescues below, and it could not reproduce the 2026-12-17
/// cap bugs from Oliver's recordings.
///
/// Make a new value for every step.
public struct StepBudget: Equatable, Sendable {
    /// Models smaller than this decode slowly enough that a 2,048-token step
    /// is minutes of spiral, so their steps are capped lower.
    public static let smallModelBytes: Int64 = 1_800_000_000
    /// The cap for a small model's step (a whole one-page file measured ~600).
    public static let smallModelStepTokens = 1_024
    /// Floor for the visible answer budget when the user explicitly turns
    /// Thinking on, so reasoning replies are not strangled at 512/1,024 tokens.
    public static let thinkingAnswerFloorTokens = 2_048
    /// The most one step may write to finish a call or a code block it started,
    /// when the context has the room. A whole site in one
    /// file measured 4,600-5,200 tokens from LFM3 1.7B and 6,300-6,900 (24-27 KB)
    /// from Bonsai 2 4B; the mode's 2,048 could never hold it (iPhone,
    /// 2026-12-25: stopped at 22% of 16K). `ExactEdit.newFileLimit` matches.
    public static let fileStepTokens = 8_192
    /// Kept free in the context when a step is allowed to grow.
    public static let contextMargin = 128

    /// Dedicated token budget for `<think>...</think>` when Thinking is on (0 when off).
    public let thinkingLimit: Int
    /// Dedicated token budget for the visible answer or tool call after thinking.
    public let answerLimit: Int
    /// The step's combined first limit (`answerLimit + thinkingLimit`).
    public let replyLimit: Int
    /// The most a step may grow to when the room left in the context is not
    /// known, and only to finish a tool call or code block it started.
    public let fullReplyLimit: Int
    /// The limit now: `replyLimit`, or more once a cut call is being finished.
    public private(set) var stepLimit: Int

    public static func isSmallModel(bytes: Int64) -> Bool {
        bytes > 0 && bytes < smallModelBytes
    }

    /// - Parameters:
    ///   - modeReplyTokens: the mode's normal limit (`ChatMode.replyTokens(writing:)`).
    ///   - smallModel: see `isSmallModel(bytes:)`.
    ///   - thinking: Thinking is on for this chat; gets a separate, higher thinking
    ///     budget plus an unthrottled answer budget so deep reasoning can finish.
    ///   - contextTokens: the context window. A step's answer budget starts with at
    ///     most a quarter of it: at 4K, 2,048 for the reply plus the Work prompt left
    ///     no room for the chat. 8K and up are not affected, and an open call can still grow.
    public init(modeReplyTokens: Int, smallModel: Bool, thinking: Bool, contextTokens: Int? = nil) {
        let thoughtBudget = thinking ? AgentPrompt.thinkingBudget(contextTokens: contextTokens) : 0
        var base: Int
        if thinking {
            base = max(modeReplyTokens, Self.thinkingAnswerFloorTokens)
        } else {
            base = smallModel ? min(modeReplyTokens, Self.smallModelStepTokens) : modeReplyTokens
        }
        if let contextTokens, contextTokens > 0 { base = min(base, contextTokens / 4) }
        thinkingLimit = thoughtBudget
        answerLimit = base
        replyLimit = base + thoughtBudget
        fullReplyLimit = max(modeReplyTokens, base) + thoughtBudget
        stepLimit = replyLimit
    }

    /// Budget for continuing a reply whose thought is already closed: gives a
    /// fresh `answerLimit` without re-adding the thinking budget.
    public mutating func useAnswerLimitOnly() {
        stepLimit = answerLimit
    }

    /// The step wrote as much as it may. Output at the limit may be cut short,
    /// so it must not run as a tool call.
    public func reachedLimit(_ tokenCount: Int) -> Bool {
        tokenCount >= stepLimit
    }

    /// The limit for the pass that follows a thought cut by `ThinkingBudget`.
    /// When thinking has its own dedicated budget, the full `answerLimit` stays
    /// intact even if thought-token estimation ran slightly over.
    public func limitAfterThought(thoughtTokens: Int) -> Int {
        guard thinkingLimit == 0 else { return answerLimit }
        return max(1, replyLimit - thoughtTokens)
    }

    /// When the cap cut a tool call or a code block in the middle, raise this
    /// step's limit and return the next pass's limit, so the model can finish
    /// it. Prose and thinking stay capped. Nil when the step is done.
    /// Pass `stoppedEarly` when a guard (repetition, a finished call) ended the pass.
    /// `contextRoom` is how many more tokens fit in the context after what is
    /// written so far; nil when the runtime does not say.
    public mutating func extendForOpenCall(output: String, tokenCount: Int, stoppedEarly: Bool = false,
                                           contextRoom: Int? = nil) -> Int? {
        guard !stoppedEarly, tokenCount >= stepLimit,
              ToolCallText.hasOpenCall(output) || ToolCallText.hasOpenCodeBlock(output) else { return nil }
        var target = fullReplyLimit
        if let contextRoom {
            // Reading-only steps (512 tokens) have no file to finish.
            let most = fullReplyLimit >= AgentPrompt.writingReplyTokens ? max(fullReplyLimit, Self.fileStepTokens) : fullReplyLimit
            target = min(most, tokenCount + contextRoom - Self.contextMargin)
        }
        guard target > tokenCount else { return nil }
        stepLimit = target
        return target - tokenCount
    }

    /// A step that reached the limit still inside its thought has nothing that
    /// can run. It should be dropped and redone once with thinking off.
    public func shouldRedoWithoutThinking(thinking: Bool, output: String, tokenCount: Int) -> Bool {
        thinking && reachedLimit(tokenCount)
            && !ThinkingBudget.closeTags.contains(where: { output.contains($0) })
    }
}
