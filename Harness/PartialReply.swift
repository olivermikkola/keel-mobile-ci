import Foundation

/// What a model had written when its step was cut or stopped, kept so that
/// Continue goes on from the exact character instead of starting over, and so
/// that a half-written file is not thrown away (iPhone, 2026-12-26: Continue
/// sent "Continue from where you stopped." without the text, and LFM3 began
/// the whole page again).
public struct PartialReply: Codable, Equatable, Sendable {
    /// The most text worth keeping; a new file may hold 32 KB.
    public static let maxBytes = 48 * 1_024
    /// A shorter file is not worth a draft.
    public static let minFileBytes = 200

    /// The raw output, without its reasoning.
    public let text: String
    /// Call formats differ, so only the same family can go on.
    public let family: String

    /// Nil when there is nothing to go on from: an open thought, a finished
    /// call, or no text.
    /// - Parameter thinking: the step ran with Thinking, so text before a
    ///   closing tag is a thought even without an opening one.
    init?(output: String, family: ModelFamily, thinking: Bool) {
        var text = Substring(output)
        let close = ThinkingBudget.closeTags.compactMap { text.range(of: $0, options: .backwards)?.upperBound }.max()
        if let close {
            text = text[close...]
        } else if thinking || text.contains("<think") || text.contains("<thought") {
            return nil
        }
        let kept = String(text.drop(while: \.isWhitespace))
        guard !kept.isEmpty, kept.utf8.count <= Self.maxBytes else { return nil }
        if !ToolCallText.hasOpenCall(kept),
           ["</tool_call>", "</function>", "<|tool_call_end|>"].contains(where: { kept.contains($0) }) { return nil }
        self.text = kept
        self.family = family.rawValue
    }

    /// The file the text was in the middle of writing, as the call that would
    /// have created it: `create_file`, or `cat > page.html <<'EOF'` in `shell`.
    var openFile: DirectorCall? {
        guard ToolCallText.hasOpenCall(text) else { return nil }
        let starts = ["<function=create_file>", "<function name=\"create_file\">", "<function=shell>", "<function name=\"shell\">"]
        guard let open = starts.compactMap({ text.range(of: $0, options: .backwards) }).max(by: { $0.lowerBound < $1.lowerBound }) else { return nil }
        let body = String(text[open.upperBound...])
        let path: String, raw: String
        if text[open].contains("create_file") {
            guard let written = Self.value("path", in: body, closed: true),
                  let content = Self.value("new_text", in: body, closed: false) else { return nil }
            (path, raw) = (written, content)
        } else {
            guard let command = Self.value("command", in: body, closed: false),
                  let match = command.range(of: #"^\s*cat\s*>\s*[^\s<>|&;]+\s*<<-?\s*['"]?[A-Za-z_]+['"]?[ \t]*\n"#, options: .regularExpression) else { return nil }
            let head = String(command[match])
            guard let from = head.firstIndex(of: ">"), let to = head.range(of: "<<")?.lowerBound else { return nil }
            path = head[head.index(after: from)..<to].trimmingCharacters(in: CharacterSet(charactersIn: " \t'\""))
            raw = String(command[match.upperBound...])
        }
        // The last line is usually half a tag.
        var content = Substring(raw)
        if let lastBreak = content.lastIndex(where: \.isNewline) { content = content[..<lastBreak] }
        guard content.utf8.count >= Self.minFileBytes else { return nil }
        let new = String(content)
        return DirectorCall(name: "create_file",
                            arguments: ["path": RepositoryCall.normalizedPath(path), "new_text": ToolRegistry.decodeXMLEntities(new)],
                            rawArguments: ["path": path, "new_text": new])
    }

    /// One argument in either call format. `closed` asks for its closing tag.
    private static func value(_ key: String, in body: String, closed: Bool) -> String? {
        for (open, close) in [("<parameter=\(key)>", "</parameter>"), ("<param name=\"\(key)\">", "</param>")] {
            guard let start = body.range(of: open)?.upperBound else { continue }
            let rest = body[start...]
            if let end = rest.range(of: close)?.lowerBound { return RepositoryCall.unwrapLine(String(rest[..<end])) }
            guard !closed else { return nil }
            var text = rest
            if text.first?.isNewline == true { text = text.dropFirst() }
            return String(text)
        }
        return nil
    }
}
