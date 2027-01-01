import Foundation

/// The prose of a reply (everything outside its code fences), split into the
/// blocks a chat shows: headings, paragraphs, lists, quotes, tables and rules.
/// Small models write Markdown whether asked to or not; shown raw it reads as
/// stray `#`, `**` and `|`. Only the block structure is decided here. Inline
/// marks (bold, italic, inline code) are left in the text for the view.
public enum ProseBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case list([Item])
    case quote(String)
    case table(header: [String], rows: [[String]])
    case math(String)
    case rule

    public struct Item: Equatable, Sendable {
        /// What is drawn before the text: "•", "1.", "☐" or "☑".
        public let marker: String
        /// Nesting, 0 for the outer list. Capped at `maxDepth`.
        public let depth: Int
        public let text: String

        public init(marker: String, depth: Int, text: String) {
            self.marker = marker; self.depth = depth; self.text = text
        }
    }

    public static let maxDepth = 3
    /// Bound grid work while allowing wide comparison tables to scroll horizontally.
    public static let maxColumns = 16

    public static func parse(_ source: String) -> [ProseBlock] {
        var blocks: [ProseBlock] = []
        var paragraph: [String] = []
        var items: [Item] = []
        var quote: [String] = []

        func flushParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
        }
        func flushList() { if !items.isEmpty { blocks.append(.list(items)); items = [] } }
        func flushQuote() { if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))); quote = [] } }
        func flushAll() { flushParagraph(); flushList(); flushQuote() }

        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            defer { index += 1 }

            if trimmed.isEmpty {
                // A blank line ends a paragraph or quote. A list stays open: models
                // often put blank lines between its items.
                flushParagraph(); flushQuote()
                continue
            }
            if let (mathText, endIndex) = displayMath(in: lines, from: index) {
                flushAll()
                blocks.append(.math(MathFormat.render(mathText)))
                index = endIndex
                continue
            }
            if index + 1 < lines.count, let header = tableHeader(trimmed, nextLine: lines[index + 1]) {
                flushAll()
                var rows: [[String]] = []
                var next = index + 2
                while next < lines.count, let row = cells(lines[next].trimmingCharacters(in: .whitespaces), atLeast: 1) {
                    // Rows are fitted to the header: short ones padded, long ones cut.
                    rows.append((row + Array(repeating: "", count: header.count)).prefix(header.count).map { $0 })
                    next += 1
                }
                blocks.append(.table(header: header, rows: rows))
                index = next - 1
                continue
            }
            if let heading = heading(trimmed) {
                flushAll(); blocks.append(heading); continue
            }
            if isRule(trimmed) {
                flushAll(); blocks.append(.rule); continue
            }
            if let item = item(line) {
                flushParagraph(); flushQuote(); items.append(item); continue
            }
            if trimmed.hasPrefix(">") {
                flushParagraph(); flushList()
                quote.append(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)); continue
            }
            // An indented line right after a list item continues that item.
            if let last = items.last, paragraph.isEmpty, line.first == " " || line.first == "\t",
               index > 0, !lines[index - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                items[items.count - 1] = Item(marker: last.marker, depth: last.depth, text: last.text + " " + trimmed)
                continue
            }
            flushList(); flushQuote()
            paragraph.append(trimmed)
        }
        flushAll()
        return blocks
    }

    /// Text made safe to hand to an inline Markdown renderer: a link becomes
    /// its text followed by the address in brackets, so the address a model
    /// wrote is always visible and never a hidden tap target, and `<` is
    /// escaped so tag-like text is shown instead of being read as HTML.
    public static func inlineSafe(_ text: String) -> String {
        let mathExpanded = MathFormat.renderInline(text)
        var result = ""
        var rest = Substring(mathExpanded)
        while let open = rest.firstIndex(of: "[") {
            let after = rest[rest.index(after: open)...]
            guard let close = after.firstIndex(of: "]"),
                  after[after.index(after: close)...].first == "(",
                  let end = after[close...].firstIndex(of: ")"),
                  !after[..<close].contains("\n") else {
                result += rest[...open]; rest = after; continue
            }
            var before = rest[..<open]
            if before.last == "!" { before = before.dropLast() }   // an image: show it as a link
            let label = after[..<close]
            let address = after[after.index(close, offsetBy: 2)..<end].trimmingCharacters(in: .whitespaces)
            result += before
            result += address.isEmpty || address == label ? String(label) : "\(label) (\(address))"
            rest = after[after.index(after: end)...]
        }
        result += rest
        let escaped = escapeArithmeticAsterisks(result)
        return escaped.replacingOccurrences(of: "<", with: "\\<")
    }

    /// Escapes single intraword multiplication asterisks (such as `5*6=30`,
    /// `5*6*2*4`, `3*(x+1)`, `(A+B)*C`, `n*2`) outside inline code spans so
    /// CommonMark does not swallow `*` as italics (`56=30`, `5624`). Leaves
    /// `*italic*`, `**bold**`, and backtick code spans untouched.
    private static func escapeArithmeticAsterisks(_ text: String) -> String {
        guard text.contains("*") else { return text }
        let chars = Array(text)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n + 8)
        var i = 0
        while i < n {
            // Preserve inline code spans (`...`, ``...``) verbatim.
            if chars[i] == "`" {
                var run = 0
                while i + run < n && chars[i + run] == "`" { run += 1 }
                var j = i + run
                var closed = false
                while j < n {
                    if chars[j] == "`" {
                        var closeRun = 0
                        while j + closeRun < n && chars[j + closeRun] == "`" { closeRun += 1 }
                        if closeRun == run {
                            out.append(contentsOf: chars[i..<(j + closeRun)])
                            i = j + closeRun
                            closed = true
                            break
                        }
                        j += closeRun
                    } else {
                        j += 1
                    }
                }
                if !closed {
                    out.append(contentsOf: chars[i..<(i + run)])
                    i += run
                }
                continue
            }
            // Keep backslash-escaped characters verbatim.
            if chars[i] == "\\", i + 1 < n {
                out.append(chars[i])
                out.append(chars[i + 1])
                i += 2
                continue
            }
            if chars[i] == "*" {
                let prevIsStar = i > 0 && chars[i - 1] == "*"
                let nextIsStar = i + 1 < n && chars[i + 1] == "*"
                if !prevIsStar && !nextIsStar && i > 0 && i + 1 < n {
                    let prev = chars[i - 1]
                    let next = chars[i + 1]
                    let digitOrCloseParenBefore = (prev.isASCII && prev.isNumber) || prev == ")"
                    let exprAfter = (next.isASCII && next.isNumber) || next == "(" || (next.isASCII && next.isLetter)
                    let varTimesDigit = (prev.isASCII && prev.isLetter) && (next.isASCII && next.isNumber)
                    if (digitOrCloseParenBefore && exprAfter) || varTimesDigit {
                        out.append("\\*")
                        i += 1
                        continue
                    }
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func heading(_ trimmed: String) -> ProseBlock? {
        let level = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(level) else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.first == " " else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") { text = String(text.dropLast()) }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : .heading(level: level, text: text)
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let marks = trimmed.filter { $0 != " " }
        guard marks.count >= 3, let first = marks.first, "-*_".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    private static func item(_ line: String) -> Item? {
        var indent = 0
        var body = Substring(line)
        while let first = body.first, first == " " || first == "\t" {
            indent += first == "\t" ? 4 : 1; body = body.dropFirst()
        }
        let depth = min(indent / 2, maxDepth)
        if let first = body.first, "-*+•".contains(first), body.dropFirst().first == " " {
            let text = body.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            for (box, marker) in [("[ ] ", "☐"), ("[x] ", "☑"), ("[X] ", "☑")] where text.hasPrefix(box) {
                return Item(marker: marker, depth: depth, text: String(text.dropFirst(box.count)))
            }
            return Item(marker: "•", depth: depth, text: text)
        }
        let digits = body.prefix(while: { $0.isASCII && $0.isNumber })
        guard (1...3).contains(digits.count) else { return nil }
        let after = body.dropFirst(digits.count)
        guard let mark = after.first, mark == "." || mark == ")", after.dropFirst().first == " " else { return nil }
        let text = after.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : Item(marker: "\(digits).", depth: depth, text: text)
    }

    /// The cells of a table row, or nil when the line is not one.
    private static func cells(_ trimmed: String, atLeast minimum: Int = 2) -> [String]? {
        guard trimmed.contains("|") else { return nil }
        var parts: [String] = []
        var current = ""
        var escaped = false
        for character in trimmed {
            if escaped { current.append(character); escaped = false }
            else if character == "\\" { escaped = true; current.append(character) }
            else if character == "|" { parts.append(current); current = "" }
            else { current.append(character) }
        }
        parts.append(current)
        if trimmed.hasPrefix("|") { parts.removeFirst() }
        if trimmed.hasSuffix("|"), !parts.isEmpty { parts.removeLast() }
        let result = parts.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "|") }
        return result.count >= minimum && result.count <= maxColumns ? result : nil
    }

    /// Recognizes a pipe-table header whose next line is a matching separator,
    /// including headers where a small model left a stray leading `#` before `|`.
    private static func tableHeader(_ trimmed: String, nextLine: String) -> [String]? {
        if let header = cells(trimmed), isSeparator(nextLine, columns: header.count) {
            return header
        }
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        if (1...6).contains(hashes) {
            let afterHashes = trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
            if afterHashes.hasPrefix("|"),
               let header = cells(afterHashes),
               isSeparator(nextLine, columns: header.count) {
                return header
            }
        }
        return nil
    }

    /// Recognizes a display math block delimited by `\[ ... \]` or `$$ ... $$`
    /// (single-line or multi-line). Returns the raw LaTeX body and last line index.
    private static func displayMath(in lines: [String], from start: Int) -> (String, Int)? {
        let trimmed = lines[start].trimmingCharacters(in: .whitespaces)
        for (open, close) in [("\\[", "\\]"), ("$$", "$$")] {
            guard trimmed.hasPrefix(open) else { continue }
            let afterOpen = String(trimmed.dropFirst(open.count))
            // Single-line form: \[ ... \] or $$ ... $$
            if afterOpen.hasSuffix(close), afterOpen.count >= close.count {
                let inner = String(afterOpen.dropLast(close.count)).trimmingCharacters(in: .whitespaces)
                guard !inner.isEmpty else { return nil }
                return (inner, start)
            }
            // Multi-line form: opening delimiter at line start, closing delimiter on a later line.
            var body: [String] = []
            let firstRest = afterOpen.trimmingCharacters(in: .whitespaces)
            if !firstRest.isEmpty { body.append(firstRest) }
            var next = start + 1
            while next < lines.count && next - start <= 40 {
                let lineTrimmed = lines[next].trimmingCharacters(in: .whitespaces)
                if lineTrimmed == close {
                    let joined = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    return joined.isEmpty ? nil : (joined, next)
                }
                if lineTrimmed.hasSuffix(close) {
                    let before = String(lineTrimmed.dropLast(close.count)).trimmingCharacters(in: .whitespaces)
                    if !before.isEmpty { body.append(before) }
                    let joined = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    return joined.isEmpty ? nil : (joined, next)
                }
                body.append(lines[next])
                next += 1
            }
            return nil
        }
        return nil
    }

    /// The `|---|:--:|` line under a table header, with the header's column count.
    private static func isSeparator(_ line: String, columns: Int) -> Bool {
        guard let parts = cells(line.trimmingCharacters(in: .whitespaces)), parts.count == columns else { return false }
        return parts.allSatisfy { part in
            let dashes = part.filter { $0 == "-" }.count
            return dashes >= 1 && part.allSatisfy { "-: ".contains($0) }
        }
    }
}
