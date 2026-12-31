import Foundation

/// What Keel itself can say about a web page a small model wrote or a person
/// pasted, using the same parser as the review card (`SyntaxCheck`).
///
/// One stray `}` stops a page's whole script. LFM3 1.7B wrote such a page on
/// Oliver's iPhone (2026-12-26). Asked what was wrong with it, LFM3 and Bonsai 4B
/// found the bracket in 0 of 6 answers and named other, wrong causes. So the
/// finding is stated by Keel, not left to the model.
public enum PageCheck {
    typealias Checker = (_ path: String, _ text: String) -> SyntaxCheckResult?

    public struct Mended: Equatable, Sendable {
        public let text: String
        /// The removed line, from 1, and what it held.
        public let line: Int
        public let removed: String
    }

    /// A whole page inside a message: from its doctype or `<html` to the last `</html>`.
    public static func page(in message: String) -> String? {
        guard let end = message.range(of: "</html>", options: [.caseInsensitive, .backwards]) else { return nil }
        let head = message[..<end.lowerBound]
        guard let start = head.range(of: "<!doctype html", options: .caseInsensitive)
                ?? head.range(of: "<html", options: .caseInsensitive) else { return nil }
        return String(message[start.lowerBound..<end.upperBound])
    }

    /// Removes one line that holds only closing brackets, when the checker
    /// stops on that line and the page has no error without it.
    public static func mend(path: String, text: String) -> Mended? { mend(path: path, text: text, check: SyntaxCheck.inspect) }

    static func mend(path: String, text: String, check: Checker) -> Mended? {
        guard let fault = check(path, text), !fault.isValid, let line = fault.line else { return nil }
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.indices.contains(line - 1) else { return nil }
        let removed = lines[line - 1].trimmingCharacters(in: .whitespaces)
        guard !removed.isEmpty, removed.allSatisfy({ "})];".contains($0) }), removed != ";" else { return nil }
        lines.remove(at: line - 1)
        let fixed = lines.joined(separator: "\n")
        guard check(path, fixed)?.isValid == true else { return nil }
        return Mended(text: fixed, line: line, removed: removed)
    }

    /// For the model, after it wrote a file that does not parse: the error,
    /// the lines around it, and what to do. Nil when nothing is wrong.
    public static func repairNote(path: String, text: String) -> String? { repairNote(path: path, text: text, check: SyntaxCheck.inspect) }

    static func repairNote(path: String, text: String, check: Checker) -> String? {
        guard let fault = check(path, text), !fault.isValid else { return nil }
        var note = "\nKeel checked \(path) and it does not work yet. \(fault.message)"
        if let line = fault.line, let around = excerpt(text, line: line) {
            note += "\nThe error is on line \(line), the last of these lines:\n\(around)"
        }
        return note + "\nFix only this error now with propose_edit, then answer."
    }

    /// For the person who pasted or attached a page: a plain sentence, shown
    /// above the model's answer. Nil when there is no page or no error.
    public static func finding(in message: String) -> String? { finding(in: message, check: SyntaxCheck.inspect) }

    static func finding(in message: String, check: Checker) -> String? {
        guard let page = page(in: message), let fault = check("index.html", page), !fault.isValid else { return nil }
        if let mended = mend(path: "index.html", text: page, check: check) {
            return "**Keel checked the page:** there is an extra `\(mended.removed)` on line \(mended.line), and it breaks the page's code. Delete that line. The page may have other problems too."
        }
        let place = fault.line.map { " on line \($0)" } ?? ""
        return "**Keel checked the page:** its code has an error\(place): \(fault.message)"
    }

    /// The faulty line and up to five before it, as they are, so the model can copy them.
    static func excerpt(_ text: String, line: Int) -> String? {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.indices.contains(line - 1) else { return nil }
        return lines[max(0, line - 6)...(line - 1)].map { String($0.prefix(300)) }.joined(separator: "\n")
    }
}
