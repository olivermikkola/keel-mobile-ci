import Foundation

/// The model's checklist, reduced to what a phone strip can show: which step it
/// is on, how far through it is, and nothing invented when the model never
/// wrote a plan.
public struct ComputerPlanStep: Equatable, Identifiable, Sendable {
    public enum State: Equatable, Sendable {
        case done
        case current
        case upcoming
    }

    public let id: Int
    public let title: String
    public let state: State

    public var isCurrent: Bool { state == .current }
    public var isDone: Bool { state == .done }
}

public enum ComputerPlan {
    /// A phone strip shows five steps without scrolling; a longer list keeps
    /// the current step visible and trims the rest.
    public static let visibleSteps = 5

    /// Steps in order, with `in_progress` marked as current. When the model
    /// marked several in progress (it does), the first one wins so the strip
    /// never shows two "now" rows.
    public static func steps(from raw: [ComputerTodoStep]?) -> [ComputerPlanStep] {
        guard let raw, !raw.isEmpty else { return [] }
        var seenCurrent = false
        return raw.enumerated().map { index, step in
            let status = step.status.lowercased()
            let state: ComputerPlanStep.State
            if status == "completed" {
                state = .done
            } else if status == "in_progress", !seenCurrent {
                seenCurrent = true
                state = .current
            } else {
                state = .upcoming
            }
            return ComputerPlanStep(
                id: index,
                title: step.description.trimmingCharacters(in: .whitespacesAndNewlines),
                state: state
            )
        }
    }

    public static func doneCount(_ steps: [ComputerPlanStep]) -> Int {
        steps.filter(\.isDone).count
    }

    /// "2 of 5". `nil` with no plan, so nothing is rendered rather than "0 of 0".
    public static func progressLine(_ steps: [ComputerPlanStep]) -> String? {
        guard !steps.isEmpty else { return nil }
        return "\(doneCount(steps)) of \(steps.count)"
    }

    /// The window the strip shows: the five steps around the current one, so a
    /// long plan still reads as "here is where I am".
    public static func window(_ steps: [ComputerPlanStep]) -> ArraySlice<ComputerPlanStep> {
        guard steps.count > visibleSteps else { return steps[...] }
        let current = steps.firstIndex(where: \.isCurrent) ?? doneCount(steps)
        let start = min(max(0, current - 2), steps.count - visibleSteps)
        return steps[start..<(start + visibleSteps)]
    }

    /// What the strip says when a step is running: "Running the tests".
    public static func currentTitle(_ steps: [ComputerPlanStep]) -> String? {
        steps.first(where: \.isCurrent)?.title
    }
}
