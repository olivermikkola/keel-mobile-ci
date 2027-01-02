import Foundation

/// Recovers a single Qwen-style tool call from untidy small-model output.
///
/// Small models often wrap the call in a Markdown code fence, add a sentence
/// after it, drop the closing `</tool_call>`, or leak reasoning ending in
/// `</think>` before it. Desktop Keel recovers these
/// as a text fallback. This only removes text *around* exactly one call. It
/// never invents, reorders or edits arguments; the app's strict parser still
/// validates the result. Two or more calls are ambiguous and are left as is,
/// so the strict parser rejects them.
public enum ToolCallText {
    public struct Normalized: Equatable {
        /// Text to hand to the strict parser: optional leading prose, then one call.
        public let text: String
        /// True when anything was removed or repaired.
        public let repaired: Bool
        /// Text after the call that was dropped (never executed).
        public let droppedTrailing: String
    }

    /// Trimmed text following the last `</think>` or `</thought>`, or empty when nothing follows yet.
    public static func afterThink(_ output: String) -> String {
        let closeThink = output.range(of: "</think>", options: .backwards)
        let closeThought = output.range(of: "</thought>", options: .backwards)
        let close: Range<String.Index>?
        switch (closeThink, closeThought) {
        case let (a?, b?): close = a.upperBound >= b.upperBound ? a : b
        case let (a?, nil): close = a
        case let (nil, b?): close = b
        case (nil, nil): close = nil
        }
        guard let close else { return "" }
        return String(output[close.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when the text after any reasoning has started a tool call and not
    /// closed it yet: the reply stopped in the middle of a call. A whole web
    /// page in one `create_file` does not fit a small model's 1,024-token
    /// step (iPhone, 2026-12-17), and a cut call can never run.
    public static func hasOpenCall(_ output: String) -> Bool {
        var text = Substring(output)
        for tag in ["</think>", "</thought>"] {
            if let close = text.range(of: tag, options: .backwards) { text = text[close.upperBound...] }
        }
        let openers = ["<tool_call>", "<function=", "<function ", "<|tool_call_start|>"]
        let closers = ["</tool_call>", "</function>", "<|tool_call_end|>"]
        guard let lastOpen = openers.compactMap({ text.range(of: $0, options: .backwards)?.lowerBound }).max() else { return false }
        return !closers.contains { text[lastOpen...].contains($0) }
    }

    /// True when the text after any reasoning ends inside a fenced code block:
    /// a small model often writes a whole page into the reply instead of a file.
    public static func hasOpenCodeBlock(_ output: String) -> Bool {
        var text = Substring(output)
        for tag in ["</think>", "</thought>"] {
            if let close = text.range(of: tag, options: .backwards) { text = text[close.upperBound...] }
        }
        var open = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false)
        where line.drop(while: { $0 == " " }).hasPrefix("```") { open.toggle() }
        return open
    }

    /// Strips a completed `<think>...</think>` or `<thought>...</thought>` reasoning
    /// prefix from a plain assistant reply so the chat bubble shows the final answer.
    public static func visibleReply(_ output: String) -> String {
        let (thinking, visible) = KeelToolProtocol.splitThinking(output)
        if !visible.isEmpty { return visible }
        if !thinking.isEmpty { return thinking }
        return visible
    }

    /// Shown when an answer held nothing but broken tool or reasoning text.
    public static let brokenOnly = "The model wrote a broken tool request instead of an answer. Try again, or pick a model made for tool use."

    /// The final answer as the chat shows it. Besides a reasoning prefix, it
    /// drops what a model left behind when it never wrote a valid call:
    /// `<tool_call>` and `<function…>` blocks and stray `<think>`, `</think>`,
    /// `<thought>`, `</thought>`, and parameter tags. Text inside Markdown code
    /// fences (```` ``` ```` or `~~~`) is left alone.
    /// `removed` is true when anything beyond a plain reasoning prefix went.
    public static func cleanReply(_ output: String) -> (text: String, removed: Bool) {
        let (thinking, afterThink) = KeelToolProtocol.splitThinking(output)
        let fences = KeelToolProtocol.fencedCodeRanges(in: afterThink)
        var result = ""
        var removed = thinking.contains("<tool_call>") || thinking.contains("<function")
        var pos = afterThink.startIndex

        func processPlain(_ segment: Substring) {
            var seg = String(segment)
            for pattern in strayBlocks {
                let cleaned = seg.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
                if cleaned != seg { removed = true; seg = cleaned }
            }
            let cleanedTags = seg.replacingOccurrences(of: strayTag, with: "", options: .regularExpression)
            if cleanedTags != seg { removed = true; seg = cleanedTags }
            result.append(seg)
        }

        for range in fences {
            if range.lowerBound > pos {
                processPlain(afterThink[pos..<range.lowerBound])
            }
            result.append(contentsOf: afterThink[range])
            pos = range.upperBound
        }
        if pos < afterThink.endIndex {
            processPlain(afterThink[pos..<afterThink.endIndex])
        }

        let visible = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return (visible.isEmpty && removed ? brokenOnly : visible, removed)
    }

    /// A call block, closed or running to the end of the reply.
    static let strayBlocks = [#"<tool_call>[\s\S]*?(?:</tool_call>|\z)"#,
                              #"<function(?:=|\s|>)[\s\S]*?(?:</function>|\z)"#,
                              #"<\|tool_call_start\|>[\s\S]*?(?:<\|tool_call_end\|>|\z)"#]
    /// Tags left over on their own.
    static let strayTag = #"(?:</?(?:think|thought|tool_call|function|param(?:eter)?)(?:[= ][^>\n]*)?>|<\|tool_call_(?:start|end)\|>)"#

    public static func normalize(_ output: String) -> Normalized {
        // Thinking is off, yet small models (LFM3 1.7B / Gemma-style) sometimes write their
        // reasoning and a closing </think> or </thought> before the call. The reasoning is
        // not part of the call: judge only what follows the last closing tag.
        let closeThink = output.range(of: "</think>", options: .backwards)
        let closeThought = output.range(of: "</thought>", options: .backwards)
        let lastClose: Range<String.Index>?
        switch (closeThink, closeThought) {
        case let (a?, b?): lastClose = a.upperBound >= b.upperBound ? a : b
        case let (a?, nil): lastClose = a
        case let (nil, b?): lastClose = b
        case (nil, nil): lastClose = nil
        }
        if let close = lastClose,
           !output[..<close.lowerBound].contains("<tool_call>"),
           !output[..<close.lowerBound].contains("<function"),
           output[close.upperBound...].contains("<tool_call>") || output[close.upperBound...].contains("<function=") {
            let call = normalize(String(output[close.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines))
            return Normalized(text: call.text, repaired: true, droppedTrailing: call.droppedTrailing)
        }
        let unchanged = Normalized(text: output, repaired: false, droppedTrailing: "")
        // The grammar also starts at a bare `<function=` (fine-tunes that drop
        // the wrapper). Put the wrapper back so the strict parser reads it.
        if occurrences(of: "<tool_call>", in: output) == 0, occurrences(of: "</tool_call>", in: output) == 0,
           occurrences(of: "<function=", in: output) == 1, occurrences(of: "</function>", in: output) == 1,
           let open = output.range(of: "<function="), let end = output.range(of: "</function>"),
           open.upperBound <= end.lowerBound {
            let wrapped = String(output[..<open.lowerBound]) + "<tool_call>\n" + String(output[open.lowerBound..<end.upperBound])
                + "\n</tool_call>" + String(output[end.upperBound...])
            let call = normalize(wrapped)
            return Normalized(text: call.text, repaired: true, droppedTrailing: call.droppedTrailing)
        }
        guard occurrences(of: "<tool_call>", in: output) == 1,
              occurrences(of: "<function=", in: output) == 1,
              occurrences(of: "</function>", in: output) == 1,
              occurrences(of: "</tool_call>", in: output) <= 1,
              let open = output.range(of: "<tool_call>"),
              let functionEnd = output.range(of: "</function>"),
              open.upperBound <= functionEnd.lowerBound
        else { return unchanged }

        var end = functionEnd.upperBound
        var closedByModel = false
        if let close = output.range(of: "</tool_call>", range: functionEnd.upperBound..<output.endIndex) {
            // Only whitespace or a fence may sit between </function> and </tool_call>.
            let between = output[functionEnd.upperBound..<close.lowerBound]
            if between.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                end = close.upperBound
                closedByModel = true
            } else {
                return unchanged
            }
        }

        var leading = String(output[..<open.lowerBound])
        var trailing = String(output[end...])
        leading = stripFenceOpening(leading)
        trailing = stripFenceClosing(trailing)

        let call = String(output[open.lowerBound..<end]) + (closedByModel ? "" : "\n</tool_call>")
        let text = (leading.isEmpty ? "" : leading + "\n") + call
        let droppedTrailing = trailing.trimmingCharacters(in: .whitespacesAndNewlines)
        let repaired = text != output.trimmingCharacters(in: .whitespacesAndNewlines)
        return Normalized(text: text, repaired: repaired, droppedTrailing: droppedTrailing)
    }

    static func occurrences(of needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    /// Removes a trailing ```xml / ``` line that opened a fence around the call.
    static func stripFenceOpening(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        if let last = lines.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") { lines.removeLast() }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Removes a leading ``` line that closed a fence around the call.
    static func stripFenceClosing(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        if let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "```" { lines.removeFirst() }
        return lines.joined(separator: "\n")
    }
}
