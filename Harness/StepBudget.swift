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
    /// The most one step may write to finish a call or a code block it started,
    /// when the context has the room. A whole site in one
    /// file measured 4,600-5,200 tokens from LFM3 1.7B and 6,300-6,900 (24-27 KB)
    /// from Bonsai 2 4B; the mode's 2,048 could never hold it (iPhone,
    /// 2026-12-25: stopped at 22% of 16K). `ExactEdit.newFileLimit` matches.
    public static let fileStepTokens = 8_192
    /// Kept free in the context when a step is allowed to grow.
    public static let contextMargin = 128

    /// The step's first limit.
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
    ///   - thinking: Thinking is on for this chat; each step gets the thinking budget on top.
    ///   - contextTokens: the context window. A step starts with at most a quarter
    ///     of it: at 4K, 2,048 for the reply plus the Work prompt left no room for
    ///     the chat. 8K and up are not affected, and an open call can still grow.
    public init(modeReplyTokens: Int, smallModel: Bool, thinking: Bool, contextTokens: Int? = nil) {
        let extra = thinking ? AgentPrompt.thinkingBudgetTokens : 0
        var base = smallModel ? min(modeReplyTokens, Self.smallModelStepTokens) : modeReplyTokens
        if let contextTokens, contextTokens > 0 { base = min(base, contextTokens / 4) }
        replyLimit = base + extra
        fullReplyLimit = modeReplyTokens + extra
        stepLimit = replyLimit
    }

    /// The step wrote as much as it may. Output at the limit may be cut short,
    /// so it must not run as a tool call.
    public func reachedLimit(_ tokenCount: Int) -> Bool {
        tokenCount >= stepLimit
    }

    /// The limit for the pass that follows a thought cut by `ThinkingBudget`.
    public func limitAfterThought(thoughtTokens: Int) -> Int {
        max(1, replyLimit - thoughtTokens)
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
