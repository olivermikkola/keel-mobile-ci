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

    /// The step's first limit.
    public let replyLimit: Int
    /// The most a step may grow to, and only to finish a tool call it started.
    public let fullReplyLimit: Int
    /// The limit now: `replyLimit`, or `fullReplyLimit` once a cut call is being finished.
    public private(set) var stepLimit: Int

    public static func isSmallModel(bytes: Int64) -> Bool {
        bytes > 0 && bytes < smallModelBytes
    }

    /// - Parameters:
    ///   - modeReplyTokens: the mode's normal limit (`ChatMode.replyTokens(writing:)`).
    ///   - smallModel: see `isSmallModel(bytes:)`.
    ///   - thinking: Thinking is on for this chat; each step gets the thinking budget on top.
    public init(modeReplyTokens: Int, smallModel: Bool, thinking: Bool) {
        let extra = thinking ? AgentPrompt.thinkingBudgetTokens : 0
        let base = smallModel ? min(modeReplyTokens, Self.smallModelStepTokens) : modeReplyTokens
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

    /// When the cap cut a tool call in the middle, raise this step's limit to
    /// the full one and return the next pass's limit, so the model can finish
    /// the call. Prose and thinking stay capped. Nil when the step is done.
    /// Pass `stoppedEarly` when a guard (repetition, a finished call) ended the pass.
    public mutating func extendForOpenCall(output: String, tokenCount: Int, stoppedEarly: Bool = false) -> Int? {
        guard !stoppedEarly, tokenCount >= stepLimit, stepLimit < fullReplyLimit,
              ToolCallText.hasOpenCall(output) else { return nil }
        stepLimit = fullReplyLimit
        return max(1, stepLimit - tokenCount)
    }

    /// A step that reached the limit still inside its thought has nothing that
    /// can run. It should be dropped and redone once with thinking off.
    public func shouldRedoWithoutThinking(thinking: Bool, output: String, tokenCount: Int) -> Bool {
        thinking && reachedLimit(tokenCount)
            && !ThinkingBudget.closeTags.contains(where: { output.contains($0) })
    }
}
