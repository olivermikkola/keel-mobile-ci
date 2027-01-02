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

    /// The raw assistant-prefix output kept for continuation. When
    /// `includesThinking == true`, this starts right after the prompt's
    /// `<think>\n` opener so resuming matches the KV cache verbatim.
    public let text: String
    /// Call formats differ, so only the same family can go on.
    public let family: String
    /// True when `text` begins inside the prompt's `<think>\n` block (either
    /// an open thought or `<thought>...</think>\n\n<visible>`). Nil/false for
    /// post-thinking or non-thinking partials.
    public let includesThinking: Bool?

    /// True when `includesThinking == true` and the kept prefix already closed its thought.
    public var hasClosedThought: Bool {
        includesThinking == true && ThinkingBudget.closeTags.contains(where: { text.contains($0) })
    }

    /// True when `includesThinking == true` and the kept prefix is still inside `<think>`.
    public var isOpenThought: Bool {
        includesThinking == true && !hasClosedThought
    }

    /// True when the kept prefix contains tool-call markup that is specific to `family`.
    public var containsToolMarkup: Bool {
        let visible = visiblePortion
        return visible.contains("<tool_call") || visible.contains("<function") || visible.contains("<|tool_call_start|>")
    }

    /// The portion of `text` after any closing thinking tag (or empty when still inside an open thought).
    public var visiblePortion: Substring {
        var slice = Substring(text)
        if let close = ThinkingBudget.closeTags.compactMap({ slice.range(of: $0, options: .backwards)?.upperBound }).max() {
            slice = slice[close...]
        } else if includesThinking == true {
            return ""
        }
        return slice
    }

    /// True when a plain user message is an unambiguous request to continue a cut
    /// or paused reply (English and Finnish), so typing "Continue" or "Jatka"
    /// resumes the assistant prefix instead of starting a new user turn.
    public static func isContinuationPrompt(_ raw: String) -> Bool {
        var normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while let last = normalized.last, ".!…,:;?".contains(last) {
            normalized.removeLast()
        }
        normalized = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.continuationPhrases.contains(normalized)
    }

    private static let continuationPhrases: Set<String> = [
        "continue",
        "please continue",
        "continue please",
        "continue from where you stopped",
        "keep going",
        "go on",
        "carry on",
        "finish",
        "finish it",
        "finish your reply",
        "finish the reply",
        "finish writing",
        "keep writing",
        "jatka",
        "jatka loppuun",
        "jatka siitä mihin jäit",
    ]

    /// Nil when there is nothing to go on from: a finished call, no text, or
    /// (unless `preserveThinking` is true) an open thought.
    /// - Parameters:
    ///   - thinking: the step ran with Thinking, so text before a closing tag
    ///     is a thought even without an opening one.
    ///   - preserveThinking: when true and `thinking` is true, keeps the raw
    ///     prefix starting right after `<think>\n` (including an open or closed
    ///     thought) so continuation reuses the KV cache and keeps reasoning state.
    init?(output: String, family: ModelFamily, thinking: Bool, preserveThinking: Bool = false) {
        let close = ThinkingBudget.closeTags.compactMap { output.range(of: $0, options: .backwards)?.upperBound }.max()
        if preserveThinking, thinking {
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if let close {
                let after = String(output[close...])
                if !ToolCallText.hasOpenCall(after),
                   ["</tool_call>", "</function>", "<|tool_call_end|>"].contains(where: { after.contains($0) }) {
                    return nil
                }
            }
            if output.utf8.count <= Self.maxBytes {
                self.text = output
                self.family = family.rawValue
                self.includesThinking = true
                return
            }
            // Too large with the full thought: fall back to the visible suffix if one exists.
            guard let close else { return nil }
            let kept = String(output[close...].drop(while: \.isWhitespace))
            guard !kept.isEmpty, kept.utf8.count <= Self.maxBytes else { return nil }
            self.text = kept
            self.family = family.rawValue
            self.includesThinking = nil
            return
        }

        var text = Substring(output)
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
        self.includesThinking = nil
    }

    /// The file the text was in the middle of writing, as the call that would
    /// have created it: `create_file`, or `cat > page.html <<'EOF'` in `shell`.
    var openFile: DirectorCall? {
        let visible = String(visiblePortion)
        guard !visible.isEmpty, ToolCallText.hasOpenCall(visible) else { return nil }
        let starts = ["<function=create_file>", "<function name=\"create_file\">", "<function=shell>", "<function name=\"shell\">"]
        guard let open = starts.compactMap({ visible.range(of: $0, options: .backwards) }).max(by: { $0.lowerBound < $1.lowerBound }) else { return nil }
        let body = String(visible[open.upperBound...])
        let path: String, raw: String
        if visible[open].contains("create_file") {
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
