import Foundation

/// One line of a change as the phone shows it.
public struct ComputerReviewLine: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable { case context, removed, added }

    public let id: Int
    public let kind: Kind
    /// Safe to display: tabs widened, hidden characters spelled out, and a
    /// very long line cut (the review's note says so).
    public let text: String
    /// Line in the file before or after the change. `nil` when the computer
    /// sent a summary without line numbers.
    public let oldNumber: Int?
    public let newNumber: Int?
    /// A changed last line that has no line break after it.
    public let lacksFinalNewline: Bool
}

/// Changed lines that sit close together, with a few unchanged ones around.
public struct ComputerReviewHunk: Equatable, Identifiable, Sendable {
    public let id: Int
    /// "Line 118". `nil` when there are no line numbers.
    public let title: String?
    public let lines: [ComputerReviewLine]
}

/// A staged edit, ready to read on the phone before deciding.
public struct ComputerReview: Equatable, Sendable {
    public let hunks: [ComputerReviewHunk]
    /// Anything the lines do not show. Never left out: applying a change after
    /// a partial view has to be a knowing choice.
    public let notes: [String]
}

public enum ComputerReviews {
    static let contextLines = 3
    static let maxLineCharacters = 2_000
    /// The largest stretch without a shared unique line that is compared line
    /// by line. The comparison's memory grows with the square of this; above it
    /// the stretch is shown as removed and then added, which is still complete.
    static let maxCompared = 2_000

    public static let shortenedNote =
        "The computer sent a shortened version of this change. Open it on the computer to see all of it."
    static let longLineNote = "Very long lines are cut here. Open the file on the computer to see all of them."
    static let documentNote = "Only the document's text is shown, not its formatting."
    static let renameNote = "The content does not change. Only the name or folder does."
    static let unreadableNote = "The computer did not send this file's content, so the change cannot be shown here."
    static let emptyNote = "No text changes to show."

    /// Edits still waiting for a decision, in the computer's order.
    public static func waiting(_ edits: [ComputerStagedEdit]) -> [ComputerStagedEdit] {
        edits.filter(\.isPending)
    }

    /// Edits whose change is in the files now, so it can still be undone.
    public static func applied(_ edits: [ComputerStagedEdit]) -> [ComputerStagedEdit] {
        edits.filter { $0.status.lowercased() == "applied" }
    }

    /// What Apply all is about to do, by kind: a deleted file must not hide
    /// behind a count. "Changes 2 files, deletes 1."
    public static func applyAllConsequence(_ edits: [ComputerStagedEdit]) -> String {
        func count(_ matches: (String) -> Bool) -> Int { edits.filter { matches($0.kind.lowercased()) }.count }
        let creates = count { $0.hasPrefix("create") || $0 == "new" }
        let deletes = count { $0.hasPrefix("delete") }
        let renames = count { $0.hasPrefix("rename") }
        let changes = edits.count - creates - deletes - renames
        let parts = [("changes", changes), ("creates", creates), ("renames", renames), ("deletes", deletes)]
            .filter { $0.1 > 0 }
            .enumerated()
            .map { index, part in
                index == 0
                    ? "\(part.0.capitalized) \(part.1) file\(part.1 == 1 ? "" : "s")"
                    : "\(part.0) \(part.1)"
            }
        return parts.isEmpty ? "" : parts.joined(separator: ", ") + "."
    }

    /// Says how far Apply all got, or `nil` when everything was applied.
    public static func applyAllProblem(
        _ reply: ComputerApplyReply,
        in edits: [ComputerStagedEdit]
    ) -> String? {
        guard let failed = reply.failed else { return nil }
        let path = edits.first { $0.id == failed.id }?.path ?? "One file"
        let before = reply.applied.isEmpty ? "Nothing was applied." : "\(reply.applied.count) applied, then it stopped."
        return "\(before) \(path): \(failed.error)"
    }

    /// The file to open after `id` was decided, or `nil` when none is left.
    public static func next(after id: String, in edits: [ComputerStagedEdit]) -> String? {
        waiting(edits).first { $0.id != id }?.id
    }

    /// Why Apply, Discard and Undo are off. The computer refuses them until the reply
    /// has finished, because a running reply may still change the same file.
    public static func blockedReason(
        status: String?,
        turnID: String?,
        streaming: Bool,
        hostName: String
    ) -> String? {
        guard streaming || turnID != nil || ComputerTurnStatus.isActive(status ?? "") else { return nil }
        return "\(hostName) is still working. You can decide when it finishes."
    }

    public static func review(_ edit: ComputerStagedEdit) -> ComputerReview {
        let kind = edit.kind.lowercased()
        if kind.hasPrefix("rename") {
            return ComputerReview(hunks: [], notes: [renameNote])
        }
        let isDelete = kind.hasPrefix("delete")
        let isCreate = kind.hasPrefix("create") || kind == "new"
        let old = edit.old_content ?? (isCreate ? "" : nil)
        let new = edit.new_content ?? (isDelete ? "" : nil)
        // A create or delete needs its one real side; the other is empty.
        if let old, let new, edit.old_content != nil || edit.new_content != nil {
            var notes: [String] = []
            if edit.path.lowercased().hasSuffix(".docx") { notes.append(documentNote) }
            return finish(compare(old, new), notes: notes)
        }
        return fromDiff(edit.diff)
    }

    // MARK: Comparing two versions

    private struct SourceLine {
        let text: String
        let newline: Bool
    }

    private struct Draft {
        let kind: ComputerReviewLine.Kind
        let text: String
        let old: Int?
        let new: Int?
        var lacksNewline = false
    }

    /// Split by bytes: Swift reads "\r\n" as one character, so splitting the
    /// String itself would leave a Windows file as a single line.
    private static func split(_ text: String) -> [SourceLine] {
        guard !text.isEmpty else { return [] }
        let parts = text.utf8.split(separator: 10, omittingEmptySubsequences: false)
        var lines = parts.enumerated().map { index, part in
            SourceLine(text: String(decoding: part, as: UTF8.self), newline: index < parts.count - 1)
        }
        if let last = lines.last, last.text.isEmpty, !last.newline { lines.removeLast() }
        return lines
    }

    private static func compare(_ before: String, _ after: String) -> [[Draft]] {
        let old = split(before), new = split(after)
        // Lines become numbers by their exact bytes, so letters that merely
        // look the same still count as a change.
        var ids: [Data: Int] = [:]
        func number(_ line: SourceLine) -> Int {
            var key = Data(line.text.utf8)
            if line.newline { key.append(10) }
            if let known = ids[key] { return known }
            ids[key] = ids.count
            return ids.count - 1
        }
        let a = old.map(number), b = new.map(number)
        var pairs: [(Int, Int)] = []
        match(a, b, 0..<a.count, 0..<b.count, into: &pairs)

        var rows: [Draft] = []
        var i = 0, j = 0
        func emit(upTo oldEnd: Int, _ newEnd: Int) {
            while i < oldEnd {
                rows.append(Draft(kind: .removed, text: old[i].text, old: i + 1, new: nil, lacksNewline: !old[i].newline))
                i += 1
            }
            while j < newEnd {
                rows.append(Draft(kind: .added, text: new[j].text, old: nil, new: j + 1, lacksNewline: !new[j].newline))
                j += 1
            }
        }
        for (x, y) in pairs {
            emit(upTo: x, y)
            rows.append(Draft(kind: .context, text: old[x].text, old: x + 1, new: y + 1))
            i = x + 1
            j = y + 1
        }
        emit(upTo: old.count, new.count)
        return group(rows)
    }

    /// Finds the lines both versions share. Lines that occur once in each are
    /// fixed points first (a patience diff); what lies between them is small
    /// enough for the exact comparison.
    private static func match(
        _ a: [Int], _ b: [Int],
        _ oldRange: Range<Int>, _ newRange: Range<Int>,
        into pairs: inout [(Int, Int)]
    ) {
        var i = oldRange.lowerBound, j = newRange.lowerBound
        var iEnd = oldRange.upperBound, jEnd = newRange.upperBound
        while i < iEnd, j < jEnd, a[i] == b[j] {
            pairs.append((i, j))
            i += 1
            j += 1
        }
        var tail: [(Int, Int)] = []
        while i < iEnd, j < jEnd, a[iEnd - 1] == b[jEnd - 1] {
            iEnd -= 1
            jEnd -= 1
            tail.append((iEnd, jEnd))
        }
        if i < iEnd, j < jEnd {
            let anchors = uniqueAnchors(a, b, i..<iEnd, j..<jEnd)
            if !anchors.isEmpty {
                for (x, y) in anchors {
                    match(a, b, i..<x, j..<y, into: &pairs)
                    pairs.append((x, y))
                    i = x + 1
                    j = y + 1
                }
                match(a, b, i..<iEnd, j..<jEnd, into: &pairs)
            } else if (iEnd - i) + (jEnd - j) <= maxCompared {
                let change = Array(b[j..<jEnd]).difference(from: Array(a[i..<iEnd]))
                var removed = Set<Int>(), inserted = Set<Int>()
                for step in change {
                    switch step {
                    case .remove(let offset, _, _): removed.insert(offset)
                    case .insert(let offset, _, _): inserted.insert(offset)
                    }
                }
                let keptOld = (0..<(iEnd - i)).filter { !removed.contains($0) }
                let keptNew = (0..<(jEnd - j)).filter { !inserted.contains($0) }
                for (x, y) in zip(keptOld, keptNew) { pairs.append((i + x, j + y)) }
            }
        }
        pairs.append(contentsOf: tail.reversed())
    }

    private static func uniqueAnchors(
        _ a: [Int], _ b: [Int], _ oldRange: Range<Int>, _ newRange: Range<Int>
    ) -> [(Int, Int)] {
        func places(_ values: [Int], _ range: Range<Int>) -> [Int: Int] {
            var found: [Int: Int] = [:]
            for index in range { found[values[index]] = found[values[index]] == nil ? index : -1 }
            return found.filter { $0.value >= 0 }
        }
        let inNew = places(b, newRange)
        let shared = places(a, oldRange)
            .compactMap { value, x in inNew[value].map { (x, $0) } }
            .sorted { $0.0 < $1.0 }
        // Longest run that is in order in both versions.
        var ends: [Int] = []
        var previous = [Int](repeating: -1, count: shared.count)
        for (index, item) in shared.enumerated() {
            var low = 0, high = ends.count
            while low < high {
                let middle = (low + high) / 2
                if shared[ends[middle]].1 < item.1 { low = middle + 1 } else { high = middle }
            }
            if low > 0 { previous[index] = ends[low - 1] }
            if low == ends.count { ends.append(index) } else { ends[low] = index }
        }
        var result: [(Int, Int)] = []
        var at = ends.last ?? -1
        while at >= 0 {
            result.append(shared[at])
            at = previous[at]
        }
        return result.reversed()
    }

    private static func group(_ rows: [Draft]) -> [[Draft]] {
        var groups: [Range<Int>] = []
        for index in rows.indices where rows[index].kind != .context {
            let start = max(0, index - contextLines)
            let end = min(rows.count, index + contextLines + 1)
            if let last = groups.last, start <= last.upperBound {
                groups[groups.count - 1] = last.lowerBound..<end
            } else {
                groups.append(start..<end)
            }
        }
        return groups.map { Array(rows[$0]) }
    }

    // MARK: Reading a diff the computer made

    /// For edits without file content: a real patch from Keel Code, a list of
    /// spreadsheet cells, or the computer's shortened summary.
    private static func fromDiff(_ diff: String) -> ComputerReview {
        let lines = split(diff).map(\.text)
        return patch(lines) ?? summary(lines)
    }

    private static func summary(_ source: [String]) -> ComputerReview {
        var lines = source
        // Only the first two lines are headers: a cell may hold "-- x".
        if lines.count >= 2, lines[0].hasPrefix("--- "), lines[1].hasPrefix("+++ ") {
            lines.removeFirst(2)
        }
        guard !lines.isEmpty else { return ComputerReview(hunks: [], notes: [unreadableNote]) }
        let rows = lines.map { line -> Draft in
            if line.hasPrefix("- ") { return Draft(kind: .removed, text: String(line.dropFirst(2)), old: nil, new: nil) }
            if line.hasPrefix("+ ") { return Draft(kind: .added, text: String(line.dropFirst(2)), old: nil, new: nil) }
            return Draft(kind: .context, text: line, old: nil, new: nil)
        }
        return finish([rows], notes: lines.contains(where: isShorteningMarker) ? [shortenedNote] : [])
    }

    /// `nil` when the text is not a patch with readable line numbers. Like Keel
    /// Desktop when it applies one, this takes every line up to the next header
    /// whatever the header's counts say, so nothing that would be applied is
    /// missing here.
    private static func patch(_ lines: [String]) -> ComputerReview? {
        guard let first = lines.firstIndex(where: { $0.hasPrefix("@@") }) else { return nil }
        var groups: [[Draft]] = []
        var old = 0, new = 0, promised = 0, seen = 0
        for line in lines[first...] {
            if line.hasPrefix("@@") {
                guard let start = hunkStart(line) else { return nil }
                old = start.0
                new = start.2
                promised += start.1 + start.3
                groups.append([])
                continue
            }
            let last = groups.count - 1
            if line.hasPrefix("\\") {
                if let row = groups[last].indices.last, groups[last][row].kind != .context {
                    groups[last][row].lacksNewline = true
                }
            } else if line.hasPrefix("-") {
                groups[last].append(Draft(kind: .removed, text: String(line.dropFirst()), old: old, new: nil))
                old += 1
                seen += 1
            } else if line.hasPrefix("+") {
                groups[last].append(Draft(kind: .added, text: String(line.dropFirst()), old: nil, new: new))
                new += 1
                seen += 1
            } else {
                groups[last].append(Draft(kind: .context, text: String(line.dropFirst()), old: old, new: new))
                old += 1
                new += 1
                seen += 2
            }
        }
        // Fewer lines than the headers promised: part of the patch is missing.
        return finish(groups.filter { !$0.isEmpty }, notes: seen < promised ? [shortenedNote] : [])
    }

    /// "- ... (12 more removed lines)", which Keel Desktop writes after 80 lines.
    private static func isShorteningMarker(_ line: String) -> Bool {
        (line.hasPrefix("- ... (") && line.hasSuffix(" more removed lines)"))
            || (line.hasPrefix("+ ... (") && line.hasSuffix(" more added lines)"))
    }

    /// `@@ -118,7 +118,9 @@` as (old line, old count, new line, new count).
    private static func hunkStart(_ line: String) -> (Int, Int, Int, Int)? {
        let parts = line.split(separator: " ")
        guard parts.count >= 3, parts[0] == "@@", parts[1].hasPrefix("-"), parts[2].hasPrefix("+") else { return nil }
        func range(_ part: Substring) -> (Int, Int)? {
            let numbers = part.dropFirst().split(separator: ",")
            guard let first = numbers.first.flatMap({ Int($0) }) else { return nil }
            return (first, numbers.count > 1 ? Int(numbers[1]) ?? 1 : 1)
        }
        guard let old = range(parts[1]), let new = range(parts[2]) else { return nil }
        return (old.0, old.1, new.0, new.1)
    }

    // MARK: Display

    private static func finish(_ groups: [[Draft]], notes: [String]) -> ComputerReview {
        var notes = notes
        var id = 0
        var cut = false
        let hunks = groups.enumerated().map { index, rows -> ComputerReviewHunk in
            let lines = rows.map { row -> ComputerReviewLine in
                let shown = display(row.text)
                cut = cut || shown.cut
                defer { id += 1 }
                return ComputerReviewLine(
                    id: id, kind: row.kind, text: shown.text,
                    oldNumber: row.old, newNumber: row.new,
                    lacksFinalNewline: row.lacksNewline
                )
            }
            let start = rows.first.flatMap { $0.new ?? $0.old }
            return ComputerReviewHunk(id: index, title: start.map { "Line \($0)" }, lines: lines)
        }
        if cut { notes.append(longLineNote) }
        if hunks.isEmpty, notes.isEmpty { notes.append(emptyNote) }
        return ComputerReview(hunks: hunks, notes: notes)
    }

    /// Text of several lines with the same treatment, and never cut.
    static func readable(_ text: String) -> String {
        text.unicodeScalars
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { display(String($0), limit: .max).text }
            .joined(separator: "\n")
    }

    /// Spells out characters that are invisible or that reorder the text around
    /// them: a reviewer must not approve a line that reads differently from
    /// what the file will hold.
    private static func display(_ text: String, limit: Int = maxLineCharacters) -> (text: String, cut: Bool) {
        var out = String.UnicodeScalarView()
        var count = 0
        for scalar in text.unicodeScalars {
            if count >= limit {
                out.append(contentsOf: "…".unicodeScalars)
                return (String(out), true)
            }
            count += 1
            switch scalar.value {
            case 9:
                out.append(contentsOf: "    ".unicodeScalars)
            case 13:
                out.append(contentsOf: "␍".unicodeScalars)
            case 0..<32, 127, 0x200B, 0x200E, 0x200F, 0x202A...0x202E, 0x2060, 0x2066...0x2069, 0xFEFF:
                let hex = String(scalar.value, radix: 16, uppercase: true)
                let padded = String(repeating: "0", count: max(0, 4 - hex.count)) + hex
                out.append(contentsOf: "⟨U+\(padded)⟩".unicodeScalars)
            default:
                out.append(scalar)
            }
        }
        return (String(out), false)
    }
}

public extension ComputerStagedEdit {
    var isPending: Bool { status.lowercased() == "pending" }
}
