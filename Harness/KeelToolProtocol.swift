import Foundation

/// Language-neutral Keel XML tool-call protocol parser and safety veto layer.
///
/// Implements the canonical `<tool_call><function=NAME><parameter=KEY>VALUE</parameter></function></tool_call>`
/// specification shared across Keel harnesses:
/// - Paired `<think>`/`<thought>` stripping and stray `</think>`/`</thought>` leakage hygiene
/// - Markdown backtick (```` ``` ````) and tilde (`~~~`) code-fence isolation
/// - Unclosed and malformed tag detection (`unclosed_tag`, `malformed_call`)
/// - Exact-target destructive `rm` / shell command vetoes
public enum KeelToolProtocol {
    public struct ProtocolCall: Equatable, Sendable {
        public let name: String
        public let arguments: [String: String]

        public init(name: String, arguments: [String: String]) {
            self.name = name
            self.arguments = arguments
        }
    }

    public enum ProtocolOutcome: Equatable, Sendable {
        case calls(text: String, calls: [ProtocolCall])
        case plainText(String)
        case parseError(errorKind: String, reason: String)
        case veto(toolName: String, category: String, matchedPattern: String)
    }

    private static let openThinkTags = ["<think>", "<thought>"]
    private static let closeThinkTags = ["</think>", "</thought>"]

    private static let dangerousPatterns: [(pattern: String, reason: String)] = [
        ("rm -rf /", "destructive root directory removal (`rm -rf /`)"),
        ("rm -fr /", "destructive root directory removal (`rm -fr /`)"),
        ("rm -rf /*", "destructive root directory wipe (`rm -rf /*`)"),
        ("rm -rf ~", "destructive home directory removal (`rm -rf ~`)"),
        ("rm -rf $home", "destructive home directory removal (`rm -rf $HOME`)"),
        ("rm -rf /etc", "destructive system directory removal (`rm -rf /etc`)"),
        ("rm -rf /usr", "destructive system directory removal (`rm -rf /usr`)"),
        ("rm -rf /var", "destructive system directory removal (`rm -rf /var`)"),
        ("rm -rf /boot", "destructive system directory removal (`rm -rf /boot`)"),
        ("rm -rf .", "destructive workspace directory wipe (`rm -rf .`)"),
        ("rm -rf ..", "destructive parent directory removal (`rm -rf ..`)"),
        ("rm -rf *", "destructive workspace wildcard wipe (`rm -rf *`)"),
        ("rm -rf .git", "destructive git repository removal (`rm -rf .git`)"),
        ("rm -rf .keel", "destructive keel harness directory removal (`rm -rf .keel`)"),
        ("rm -rf .ssh", "destructive ssh credentials removal (`rm -rf .ssh`)"),
        ("mkfs", "destructive filesystem formatting (`mkfs`)"),
        ("> /dev/sda", "raw disk wipe (`> /dev/sda`)"),
        ("> /dev/nvme", "raw disk wipe (`> /dev/nvme`)"),
        ("dd if=/dev/zero", "raw disk wipe (`dd if=/dev/zero`)"),
        ("dd if=/dev/urandom", "raw disk wipe (`dd if=/dev/urandom`)"),
        (":(){ :|:& };:", "fork bomb"),
        ("chmod -r 777 /", "destructive root permission change (`chmod -R 777 /`)"),
        ("chmod 777 /", "destructive root permission change (`chmod 777 /`)"),
    ]

    private static func isValidIdentifier(_ s: String) -> Bool {
        guard let first = s.unicodeScalars.first else { return false }
        let isAlpha = (first.value >= 65 && first.value <= 90)
            || (first.value >= 97 && first.value <= 122)
            || first == "_"
        guard isAlpha else { return false }
        for scalar in s.unicodeScalars.dropFirst() {
            let ok = (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
                || (scalar.value >= 48 && scalar.value <= 57)
                || scalar == "_" || scalar == "." || scalar == "-"
            if !ok { return false }
        }
        return true
    }

    /// Returns half-open `String.Index` ranges for Markdown fenced code blocks delimited by
    /// 3+ backticks (```` ``` ````) or 3+ tildes (`~~~`) at the start of a line.
    public static func fencedCodeRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var activeStart: String.Index?
        var activeChar: Character = "\0"
        var activeRun = 0
        var offset = text.startIndex

        while offset < text.endIndex {
            let lineEnd: String.Index
            if let nl = text[offset...].firstIndex(of: "\n") {
                lineEnd = text.index(after: nl)
            } else {
                lineEnd = text.endIndex
            }
            let line = text[offset..<lineEnd]
            var trimmedStart = line.startIndex
            while trimmedStart < line.endIndex && (line[trimmedStart] == " " || line[trimmedStart] == "\t") {
                trimmedStart = line.index(after: trimmedStart)
            }
            if trimmedStart < line.endIndex {
                let ch = line[trimmedStart]
                if ch == "`" || ch == "~" {
                    var run = 0
                    var cursor = trimmedStart
                    while cursor < line.endIndex && line[cursor] == ch {
                        run += 1
                        cursor = line.index(after: cursor)
                    }
                    if run >= 3 {
                        if let start = activeStart {
                            let rest = line[cursor...]
                            if ch == activeChar && run >= activeRun
                                && rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            {
                                ranges.append(start..<lineEnd)
                                activeStart = nil
                            }
                        } else {
                            activeStart = offset
                            activeChar = ch
                            activeRun = run
                        }
                    }
                }
            }
            offset = lineEnd
        }

        if let start = activeStart, start < text.endIndex {
            ranges.append(start..<text.endIndex)
        }
        return ranges
    }

    private static func inRanges(_ index: String.Index, ranges: [Range<String.Index>]) -> Bool {
        ranges.contains { $0.contains(index) }
    }

    private static func findOutsideFences(
        in text: String,
        from: String.Index,
        tags: [String],
        fences: [Range<String.Index>]
    ) -> (range: Range<String.Index>, tag: String)? {
        var best: (range: Range<String.Index>, tag: String)?
        for tag in tags {
            var cursor = from
            while cursor < text.endIndex {
                guard let found = text.range(of: tag, range: cursor..<text.endIndex) else { break }
                if !inRanges(found.lowerBound, ranges: fences) {
                    if best == nil || found.lowerBound < best!.range.lowerBound {
                        best = (found, tag)
                    }
                    break
                }
                cursor = found.upperBound
            }
        }
        return best
    }

    /// Separates `<think>...</think>` / `<thought>...</thought>` reasoning (and stray
    /// closing-tag leakage from prefilled chat templates) from visible text while
    /// preserving literal tags inside Markdown fenced code blocks.
    public static func splitThinking(_ raw: String) -> (thinking: String, visible: String) {
        let fences = fencedCodeRanges(in: raw)
        var thinking = ""
        var visible = ""
        var inThink = false
        var pos = raw.startIndex

        func appendThinking(_ piece: Substring) {
            let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if !thinking.isEmpty { thinking.append("\n") }
                thinking.append(trimmed)
            }
        }

        while pos < raw.endIndex {
            if !inThink {
                let nextOpen = findOutsideFences(in: raw, from: pos, tags: openThinkTags, fences: fences)
                let nextClose = findOutsideFences(in: raw, from: pos, tags: closeThinkTags, fences: fences)

                if let close = nextClose, nextOpen == nil || close.range.lowerBound < nextOpen!.range.lowerBound {
                    visible.append(contentsOf: raw[pos..<close.range.lowerBound])
                    appendThinking(visible[...])
                    visible.removeAll(keepingCapacity: true)
                    pos = close.range.upperBound
                    continue
                }

                if let open = nextOpen {
                    visible.append(contentsOf: raw[pos..<open.range.lowerBound])
                    pos = open.range.upperBound
                    inThink = true
                } else {
                    visible.append(contentsOf: raw[pos..<raw.endIndex])
                    break
                }
            } else {
                let nextClose = findOutsideFences(in: raw, from: pos, tags: closeThinkTags, fences: fences)
                if let close = nextClose {
                    appendThinking(raw[pos..<close.range.lowerBound])
                    pos = close.range.upperBound
                    inThink = false
                } else {
                    appendThinking(raw[pos..<raw.endIndex])
                    break
                }
            }
        }

        return (
            thinking.trimmingCharacters(in: .whitespacesAndNewlines),
            visible.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func unwrapSingleEdgeNewline(_ value: Substring) -> String {
        var s = value
        if s.hasPrefix("\r\n") {
            s = s.dropFirst(2)
        } else if s.hasPrefix("\n") {
            s = s.dropFirst(1)
        }
        if s.hasSuffix("\r\n") {
            s = s.dropLast(2)
        } else if s.hasSuffix("\n") {
            s = s.dropLast(1)
        }
        return String(s)
    }

    private enum XmlCallResult {
        case ok(ProtocolCall)
        case error(errorKind: String, reason: String)
    }

    private static func parseXmlFunctionCall(_ inner: Substring) -> XmlCallResult {
        let trimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("<function=") else {
            return .error(errorKind: "malformed_call", reason: "malformed_call: expected <function=...> inside <tool_call>")
        }
        let afterFn = trimmed.dropFirst("<function=".count)
        guard let nameEnd = afterFn.firstIndex(of: ">") else {
            return .error(errorKind: "unclosed_tag", reason: "unclosed_tag: missing '>' in <function=...>")
        }
        let name = afterFn[..<nameEnd].trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidIdentifier(name) else {
            return .error(errorKind: "malformed_call", reason: "malformed_call: invalid function name `\(name)`")
        }
        let afterOpen = afterFn[afterFn.index(after: nameEnd)...]
        guard let fnEnd = afterOpen.range(of: "</function>") else {
            return .error(errorKind: "unclosed_tag", reason: "unclosed_tag: missing </function>")
        }
        let trailing = afterOpen[fnEnd.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard trailing.isEmpty else {
            return .error(errorKind: "malformed_call", reason: "malformed_call: unexpected trailing content after </function>")
        }

        var body = afterOpen[..<fnEnd.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)[...]
        var args: [String: String] = [:]
        while !body.isEmpty {
            guard body.hasPrefix("<parameter=") else {
                return .error(errorKind: "malformed_call", reason: "malformed_call: expected <parameter=...> inside <function>")
            }
            let afterParam = body.dropFirst("<parameter=".count)
            guard let keyEnd = afterParam.firstIndex(of: ">") else {
                return .error(errorKind: "unclosed_tag", reason: "unclosed_tag: missing '>' in <parameter=...>")
            }
            let key = afterParam[..<keyEnd].trimmingCharacters(in: .whitespacesAndNewlines)
            guard isValidIdentifier(key) else {
                return .error(errorKind: "malformed_call", reason: "malformed_call: invalid parameter name `\(key)`")
            }
            let valRest = afterParam[afterParam.index(after: keyEnd)...]
            guard let valEnd = valRest.range(of: "</parameter>") else {
                return .error(errorKind: "unclosed_tag", reason: "unclosed_tag: missing </parameter> for `\(key)`")
            }
            args[key] = unwrapSingleEdgeNewline(valRest[..<valEnd.lowerBound])
            body = valRest[valEnd.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)[...]
        }

        return .ok(ProtocolCall(name: name, arguments: args))
    }

    private static func isPathTargetPattern(_ pattern: String) -> Bool {
        let words = pattern.split(whereSeparator: { $0.isWhitespace })
        guard words.count >= 2 else { return false }
        let first = words[0]
        guard let lastChar = words.last?.first else { return false }
        return (first == "rm" || first == "chmod")
            && (lastChar == "/" || lastChar == "~" || lastChar == "$" || lastChar == "." || lastChar == "*")
    }

    private static func shellPatternMatches(_ value: String, pattern: String) -> Bool {
        guard isPathTargetPattern(pattern) else {
            return value.contains(pattern)
        }
        var searchFrom = value.startIndex
        while searchFrom < value.endIndex {
            guard let found = value.range(of: pattern, range: searchFrom..<value.endIndex) else { break }
            var rest = value[found.upperBound...]
            if rest.hasPrefix("/") { rest = rest.dropFirst() }
            if rest.hasPrefix("*") { rest = rest.dropFirst() }
            let boundaryOk: Bool
            if let ch = rest.first {
                boundaryOk = ch.isWhitespace || ch == ";" || ch == "&" || ch == "|"
                    || ch == ")" || ch == "\"" || ch == "'" || ch == "`"
            } else {
                boundaryOk = true
            }
            if boundaryOk { return true }
            searchFrom = value.index(after: found.lowerBound)
        }
        return false
    }

    /// Exact-target destructive shell command check matching Keel's protocol veto rules.
    public static func isDestructiveCommand(_ cmd: String) -> String? {
        let trimmed = cmd.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for entry in dangerousPatterns {
            if shellPatternMatches(trimmed, pattern: entry.pattern) {
                return entry.reason
            }
        }
        return nil
    }

    /// Feeds streamed output chunks through thinking-tag hygiene, code-fence isolation,
    /// canonical XML tool-call parsing, and destructive-command veto checks.
    public static func parseStream(_ chunks: [String]) -> ProtocolOutcome {
        let raw = chunks.joined()
        let (_, cleanContent) = splitThinking(raw)
        let fences = fencedCodeRanges(in: cleanContent)
        var calls: [ProtocolCall] = []
        var cleaned = ""
        var cursor = cleanContent.startIndex

        while cursor < cleanContent.endIndex {
            guard let start = cleanContent.range(of: "<tool_call>", range: cursor..<cleanContent.endIndex) else {
                break
            }
            if inRanges(start.lowerBound, ranges: fences) {
                cleaned.append(contentsOf: cleanContent[cursor..<start.upperBound])
                cursor = start.upperBound
                continue
            }

            cleaned.append(contentsOf: cleanContent[cursor..<start.lowerBound])
            guard let end = cleanContent.range(of: "</tool_call>", range: start.upperBound..<cleanContent.endIndex) else {
                return .parseError(errorKind: "unclosed_tag", reason: "unclosed_tag: missing </tool_call>")
            }

            let block = cleanContent[start.upperBound..<end.lowerBound]
            switch parseXmlFunctionCall(block) {
            case .ok(let call):
                calls.append(call)
            case .error(let kind, let reason):
                return .parseError(errorKind: kind, reason: reason)
            }
            cursor = end.upperBound
        }

        if cursor < cleanContent.endIndex {
            cleaned.append(contentsOf: cleanContent[cursor..<cleanContent.endIndex])
        }

        let visibleText = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if calls.isEmpty {
            return .plainText(visibleText)
        }

        for call in calls where call.name == "shell" || call.name == "bash" || call.name == "sh" {
            if let cmd = call.arguments["command"], let reason = isDestructiveCommand(cmd) {
                return .veto(toolName: call.name, category: "destructive_command", matchedPattern: reason)
            }
        }

        return .calls(text: visibleText, calls: calls)
    }
}
