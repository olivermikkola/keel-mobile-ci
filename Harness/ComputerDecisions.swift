import Foundation

/// A decision the paired computer is waiting on. Approvals and staged edits
/// used to be two lists rendered at whatever scroll position the model reached;
/// they are one queue now, and this is it in a form the UI can pin above the
/// composer.
public struct ComputerDecision: Equatable, Identifiable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case approval
        case edit
    }

    public let id: String
    public let kind: Kind
    /// The line the user reads first: the tool for an approval, the file for an
    /// edit.
    public let title: String
    /// What is being asked: the command or the change size.
    public let detail: String
    public let approval: ComputerApproval?
    public let edit: ComputerStagedEdit?
}

public enum ComputerDecisions {
    /// One queue, oldest kinds first: approvals before edits. An approval can
    /// unblock the run that produces more edits, so it is never shown behind
    /// one. Inside a kind, the order the computer reported is kept.
    public static func pending(
        approvals: [ComputerApproval],
        edits: [ComputerStagedEdit]
    ) -> [ComputerDecision] {
        let pendingEdits = edits.filter { $0.status.lowercased() == "pending" }
        let approvalItems = approvals.map { approval in
            ComputerDecision(
                id: "approval-\(approval.id)",
                kind: .approval,
                title: approval.tool,
                detail: approval.summary,
                approval: approval,
                edit: nil
            )
        }
        let editItems = pendingEdits.map { edit in
            ComputerDecision(
                id: "edit-\(edit.id)",
                kind: .edit,
                title: edit.path,
                detail: edit.verdict,
                approval: nil,
                edit: edit
            )
        }
        return approvalItems + editItems
    }

    /// "2 waiting", "1 waiting". `nil` when nothing is waiting, so the bar is
    /// allowed to disappear instead of showing an empty frame.
    public static func waitingLabel(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return "\(count) waiting"
    }

    /// The card is worth showing expanded when there is more than one decision:
    /// a single decision is the whole bar.
    public static func isExpandable(_ count: Int) -> Bool { count > 1 }
}

public extension ComputerStagedEdit {
    /// The one-line consequence under the file name: what happens if it is
    /// applied. Kept here so the wording is tested off-device.
    var verdict: String {
        let added = added_lines
        let removed = removed_lines
        let change = "+\(added) −\(removed)"
        switch kind.lowercased() {
        case "create", "created", "new": return "New file · \(change)"
        case "delete", "deleted": return "Delete file · \(change)"
        case "rename", "renamed":
            if let newPath = new_path, !newPath.isEmpty { return "Rename to \(newPath) · \(change)" }
            return "Rename · \(change)"
        default: return "Change file · \(change)"
        }
    }
}