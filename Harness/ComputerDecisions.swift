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
        let pendingEdits = ComputerReviews.waiting(edits)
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

/// One thing an approval is about: "Command", and the command itself.
public struct ComputerApprovalDetail: Equatable, Identifiable, Sendable {
    public let label: String
    public let value: String
    public var id: String { label }
}

public extension ComputerApproval {
    /// Longest text the card shows whole. Anything longer has to be opened
    /// before it can be allowed.
    static let cardCharacters = 160

    /// Keel Desktop asks again for every shell command, whatever was answered
    /// before, so offering "Always" there would promise something untrue.
    var canAllowAlways: Bool { tool != "run_shell" }

    /// The consequence, not the tool's inner name alone.
    func question(hostName: String) -> String {
        tool == "run_shell" ? "Run this command on \(hostName)?" : "Let \(hostName) use \(tool)?"
    }

    /// Everything the computer sent about the request, nothing left out. Hidden
    /// characters are spelled out, so a command can't look like another one.
    var details: [ComputerApprovalDetail] {
        let parsed = try? JSONSerialization.jsonObject(with: Data(arguments_json.utf8), options: .fragmentsAllowed)
        guard let fields = parsed as? [String: Any], !fields.isEmpty else {
            let raw = arguments_json.trimmingCharacters(in: .whitespacesAndNewlines)
            var rows = [ComputerApprovalDetail(label: "Request", value: ComputerReviews.readable(summary))]
            if parsed as? [String: Any] == nil, !raw.isEmpty {
                rows.append(ComputerApprovalDetail(label: "Details", value: ComputerReviews.readable(raw)))
            }
            return rows
        }
        // The command first: it is what the answer is about.
        let keys = fields.keys.sorted { $0 == "command" || ($1 != "command" && $0 < $1) }
        return keys.map { key in
            ComputerApprovalDetail(
                label: key == "command" ? "Command" : key,
                value: ComputerReviews.readable(Self.text(fields[key] ?? ""))
            )
        }
    }

    /// What the card says, and whether that is the whole request.
    var card: (text: String, isWhole: Bool) {
        let details = details
        guard details.count == 1, let only = details.first?.value,
              only.count <= Self.cardCharacters, !only.contains("\n") else {
            let first = details.first?.value ?? summary
            return (String(first.prefix(Self.cardCharacters)) + (first.count > Self.cardCharacters ? "…" : ""), false)
        }
        return (only, true)
    }

    private static func text(_ value: Any) -> String {
        if let string = value as? String { return string }
        let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes]
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: options) else { return "\(value)" }
        return String(decoding: data, as: UTF8.self)
    }
}
