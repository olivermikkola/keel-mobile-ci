import Foundation

/// Group consecutive background steps without hiding a result, failure,
/// pending decision, or anything the user said. Never changes the transcript.
struct ConversationRow: Identifiable {
    let first: ChatMessage
    var steps: [ChatMessage]
    var id: UUID { first.id }

    static func make(_ messages: [ChatMessage], compact: Bool) -> [ConversationRow] {
        // When a model edits the same local viewable file multiple times (e.g. iterating
        // on a draft page via shell/create_file), only keep the latest card prominent and
        // fold superseded drafts for that path into the collapsible Activity group.
        var latestViewableEditByPath: [String: UUID] = [:]
        if compact {
            for message in messages {
                if let edit = message.edit, edit.viewer != nil {
                    latestViewableEditByPath[edit.proposal.path] = message.id
                }
            }
        }

        var rows: [ConversationRow] = []
        for message in messages {
            let note = message.isToolCall == true
            // Rejected tool attempts can contain garbled grammar/markup; the
            // "Correct tool request" activity row immediately below already explains it.
            if note && (message.note == "Rejected" || StepNote.summary(message.text) == nil) { continue }
            let status = message.note ?? ""
            let important = status.hasPrefix("Not ") || status.hasPrefix("Needs ") || status.hasSuffix("…")
                || ["Error", "Stopped", "Rejected", "Failed", "Interrupted"].contains(status)
            let supersededLocalDraft: Bool = {
                guard compact, let edit = message.edit, edit.viewer != nil,
                      let latestID = latestViewableEditByPath[edit.proposal.path] else { return false }
                return message.id != latestID
            }()
            let routine = compact && !important && (note || (message.role == "tool" &&
                (message.edit == nil || supersededLocalDraft) &&
                message.image == nil && message.video == nil && message.activity != nil))
            if routine, let index = rows.indices.last, !rows[index].steps.isEmpty {
                rows[index].steps.append(message)
            } else {
                rows.append(ConversationRow(first: message, steps: routine ? [message] : []))
            }
        }
        return rows
    }

    static func suggestsCreation(_ text: String) -> Bool {
        let words = Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        return !words.isDisjoint(with: ["create", "make", "save", "build", "edit", "update", "change", "generate", "write"]) &&
            !words.isDisjoint(with: ["website", "file", "page", "csv", "html", "markdown", "spreadsheet",
                                     "document", "dashboard", "chart", "slides", "flashcards", "diagram", "3d", "table"])
    }
}
