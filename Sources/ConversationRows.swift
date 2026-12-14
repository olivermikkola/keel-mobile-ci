import Foundation

/// Group consecutive background steps without hiding a result, failure,
/// pending decision, or anything the user said. Never changes the transcript.
struct ConversationRow: Identifiable {
    let first: ChatMessage
    var steps: [ChatMessage]
    var id: UUID { first.id }

    static func make(_ messages: [ChatMessage], compact: Bool) -> [ConversationRow] {
        var rows: [ConversationRow] = []
        for message in messages {
            let note = message.isToolCall == true
            if note && StepNote.summary(message.text) == nil { continue }
            let status = message.note ?? ""
            let important = status.hasPrefix("Not ") || status.hasPrefix("Needs ") || status.hasSuffix("…")
                || ["Error", "Stopped", "Rejected", "Failed", "Interrupted"].contains(status)
            let routine = compact && !important && (note || (message.role == "tool" && message.edit == nil &&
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
