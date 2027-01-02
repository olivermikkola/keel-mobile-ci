import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ComputerReviewTests: XCTestCase {
    private func edit(
        _ id: String = "e1", kind: String = "edit", path: String = "src/a.rs", diff: String = "",
        status: String = "pending", old: String? = nil, new: String? = nil
    ) -> ComputerStagedEdit {
        ComputerStagedEdit(
            id: id, kind: kind, path: path, new_path: nil, summary: "", diff: diff,
            added_lines: 0, removed_lines: 0, status: status, old_content: old, new_content: new
        )
    }

    private func numbered(_ range: ClosedRange<Int>) -> [String] { range.map { "line \($0)" } }
    private func file(_ lines: [String]) -> String { lines.joined(separator: "\n") + "\n" }
    private func lines(_ review: ComputerReview, _ kind: ComputerReviewLine.Kind) -> [String] {
        review.hunks.flatMap(\.lines).filter { $0.kind == kind }.map(\.text)
    }

    /// Follows the review from the old text to the new one: every line must be
    /// where it says it is, and nothing may be missing.
    private func assertComplete(_ old: [String], _ new: [String], file: StaticString = #filePath, line: UInt = #line) {
        let review = ComputerReviews.review(edit(old: self.file(old), new: self.file(new)))
        var rebuilt: [String] = []
        var at = 0
        for row in review.hunks.flatMap(\.lines) {
            if let number = row.oldNumber {
                guard number - 1 >= at, number <= old.count else { return XCTFail("Old lines out of order", file: file, line: line) }
                rebuilt += old[at..<(number - 1)]
                at = number
                XCTAssertEqual(old[number - 1], row.text, file: file, line: line)
            }
            if row.kind != .removed {
                rebuilt.append(row.text)
                XCTAssertEqual(row.newNumber, rebuilt.count, file: file, line: line)
            }
        }
        rebuilt += old[at...]
        XCTAssertEqual(rebuilt, new, file: file, line: line)
    }

    func testChangesFarApartAreSeparateHunks() {
        let old = numbered(1...200)
        var new = old
        new[1] = "top"
        new[189] = "end"
        let review = ComputerReviews.review(edit(old: file(old), new: file(new)))
        XCTAssertEqual(review.hunks.map(\.title), ["Line 1", "Line 187"])
        XCTAssertEqual(lines(review, .removed), ["line 2", "line 190"])
        XCTAssertEqual(lines(review, .added), ["top", "end"])
        XCTAssertEqual(review.notes, [])
        assertComplete(old, new)
    }

    func testMoreThanEightyChangedLinesAreAllShown() {
        let review = ComputerReviews.review(edit(
            diff: "--- a/x\n+++ b/x\n+ ... (220 more added lines)\n",
            old: file(["start", "end"]), new: file(["start"] + numbered(1...300) + ["end"])
        ))
        XCTAssertEqual(lines(review, .added).count, 300)
        XCTAssertEqual(review.notes, [], "The full text was there, so nothing is shortened")
    }

    func testRandomEditsAreComplete() {
        var seed: UInt64 = 7
        func roll(_ limit: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(limit))
        }
        for _ in 0..<200 {
            // Few distinct lines, so many repeat and few can be fixed points.
            let old = (0..<(1 + roll(40))).map { _ in "v\(roll(12))" }
            var new = old
            for _ in 0..<(1 + roll(8)) {
                if roll(2) == 0, new.count > 1 { new.remove(at: roll(new.count)) } else { new.insert("v\(roll(14))", at: roll(new.count + 1)) }
            }
            assertComplete(old, new)
        }
    }

    func testAStretchTooLargeToCompareIsStillComplete() {
        let old = (0..<3_000).map { "old \($0 % 7)" }
        let new = (0..<3_000).map { "new \($0 % 5)" }
        assertComplete(["first"] + old + ["last"], ["first"] + new + ["last"])
    }

    func testCreateAndDeleteNeedOnlyOneSide() {
        let created = ComputerReviews.review(edit(kind: "create", new: "a\nb\n"))
        XCTAssertEqual(lines(created, .added), ["a", "b"])
        XCTAssertEqual(lines(created, .removed), [])
        let deleted = ComputerReviews.review(edit(kind: "delete", old: "a\nb\n"))
        XCTAssertEqual(lines(deleted, .removed), ["a", "b"])
    }

    func testCreateOverAnExistingFileShowsWhatIsLost() {
        let review = ComputerReviews.review(edit(kind: "create", old: "keep\nlost\n", new: "keep\n"))
        XCTAssertEqual(lines(review, .removed), ["lost"])
    }

    func testRenameAndMissingContentSaySo() {
        XCTAssertEqual(ComputerReviews.review(edit(kind: "rename", diff: "--- a\n+++ b\nrename a -> b")).notes, [ComputerReviews.renameNote])
        let binary = ComputerReviews.review(edit(kind: "delete", diff: "--- a/x\n+++ b/x\n"))
        XCTAssertEqual(binary.notes, [ComputerReviews.unreadableNote])
        XCTAssertTrue(binary.hunks.isEmpty)
    }

    func testLineEndingsAndFinalNewlineAreChanges() {
        let endings = ComputerReviews.review(edit(old: "a\r\nb\r\n", new: "a\nb\n"))
        XCTAssertEqual(lines(endings, .removed), ["a␍", "b␍"])
        XCTAssertEqual(lines(endings, .added), ["a", "b"])
        let final = ComputerReviews.review(edit(old: "a\nb\n", new: "a\nb"))
        XCTAssertEqual(final.hunks.first?.lines.last?.lacksFinalNewline, true)
        XCTAssertEqual(lines(final, .added), ["b"])
    }

    func testLookalikeAndHiddenCharactersAreVisible() {
        let accents = ComputerReviews.review(edit(old: "caf\u{E9}\n", new: "cafe\u{301}\n"))
        XCTAssertEqual(accents.hunks.count, 1, "Equal to Swift, different in the file")
        let hidden = ComputerReviews.review(edit(old: "x\n", new: "x\u{202E}y\u{200B}\tz\n"))
        XCTAssertEqual(lines(hidden, .added), ["x⟨U+202E⟩y⟨U+200B⟩    z"])
    }

    func testAVeryLongLineIsCutAndSaysSo() {
        let review = ComputerReviews.review(edit(old: "x\n", new: String(repeating: "a", count: 5_000) + "\n"))
        XCTAssertEqual(lines(review, .added).first?.count, ComputerReviews.maxLineCharacters + 1)
        XCTAssertEqual(review.notes, [ComputerReviews.longLineNote])
    }

    func testShortenedSummaryIsLabelled() {
        let review = ComputerReviews.review(edit(diff: "--- a/x\n+++ b/x\n- old\n+ new\n+ ... (4 more added lines)\n"))
        XCTAssertEqual(review.notes, [ComputerReviews.shortenedNote])
        XCTAssertEqual(lines(review, .removed), ["old"])
        XCTAssertNil(review.hunks.first?.title, "No line numbers are invented")
    }

    func testSpreadsheetCells() {
        let review = ComputerReviews.review(edit(path: "b.xlsx", diff: "--- a/b.xlsx\n+++ b/b.xlsx\n- Sheet1!B2: 10\n+ Sheet1!B2: 12\n"))
        XCTAssertEqual(lines(review, .removed), ["Sheet1!B2: 10"])
        XCTAssertEqual(lines(review, .added), ["Sheet1!B2: 12"])
        XCTAssertEqual(review.notes, [])
    }

    func testPatchKeepsItsLineNumbers() {
        let review = ComputerReviews.review(edit(diff: "--- a/x\n+++ b/x\n@@ -10,3 +10,3 @@ fn a\n keep\n-old\n+new\n keep\n@@ -40 +40 @@\n--- dashes\n+++ pluses\n"))
        XCTAssertEqual(review.hunks.map(\.title), ["Line 10", "Line 40"])
        XCTAssertEqual(review.hunks[0].lines.map(\.oldNumber), [10, 11, nil, 12])
        XCTAssertEqual(review.hunks[0].lines.map(\.newNumber), [10, nil, 11, 12])
        XCTAssertEqual(review.hunks[1].lines.map(\.text), ["-- dashes", "++ pluses"])
        XCTAssertEqual(review.notes, [])
    }

    func testPatchShowsLinesItsHeaderDoesNotCount() {
        let extra = ComputerReviews.review(edit(diff: "@@ -1 +1 @@\n-a\n+b\n+also applied\n"))
        XCTAssertEqual(lines(extra, .added), ["b", "also applied"])
        let missing = ComputerReviews.review(edit(diff: "@@ -1,9 +1,9 @@\n-a\n+b\n"))
        XCTAssertEqual(missing.notes, [ComputerReviews.shortenedNote])
    }

    func testDecisionsWaitForTheReplyToFinish() {
        func reason(_ status: String?, turn: String? = nil, streaming: Bool = false) -> String? {
            ComputerReviews.blockedReason(status: status, turnID: turn, streaming: streaming, hostName: "Studio")
        }
        XCTAssertNil(reason("done"))
        XCTAssertNil(reason("idle"))
        XCTAssertNotNil(reason("running"))
        XCTAssertNotNil(reason("waiting_approval"))
        XCTAssertNotNil(reason("idle", turn: "t1"))
        XCTAssertNotNil(reason("done", streaming: true))
    }

    func testNextFileSkipsDecidedOnes() {
        let edits = [edit("a"), edit("b", status: "applied"), edit("c")]
        XCTAssertEqual(ComputerReviews.next(after: "a", in: edits), "c")
        XCTAssertEqual(ComputerReviews.next(after: "c", in: edits), "a")
        XCTAssertNil(ComputerReviews.next(after: "a", in: [edit("a")]))
    }

    func testApplyAllNamesEveryKindOfChange() {
        func kinds(_ list: [String]) -> String {
            ComputerReviews.applyAllConsequence(list.map { edit("e", kind: $0) })
        }
        XCTAssertEqual(kinds(["edit", "modify", "create", "delete"]), "Changes 2 files, creates 1, deletes 1.")
        XCTAssertEqual(kinds(["delete"]), "Deletes 1 file.")
        XCTAssertEqual(kinds(["rename", "delete", "delete"]), "Renames 1 file, deletes 2.")
    }

    func testApplyAllSaysWhereItStopped() throws {
        func problem(_ json: String) throws -> String? {
            let reply = try JSONDecoder().decode(ComputerApplyReply.self, from: Data(json.utf8))
            return ComputerReviews.applyAllProblem(reply, in: [edit("a"), edit("b")])
        }
        XCTAssertNil(try problem(#"{"applied":["a","b"],"failed":null}"#))
        let path = edit("b").path
        XCTAssertEqual(
            try problem(#"{"applied":["a"],"failed":{"id":"b","error":"The file changed."}}"#),
            "1 applied, then it stopped. \(path): The file changed."
        )
        XCTAssertEqual(
            try problem(#"{"applied":[],"failed":{"id":"b","error":"The file changed."}}"#),
            "Nothing was applied. \(path): The file changed."
        )
    }

    func testOnlyAppliedEditsCanBeUndone() {
        let edits = [edit("a"), edit("b", status: "applied"), edit("c", status: "reverted")]
        XCTAssertEqual(ComputerReviews.applied(edits).map(\.id), ["b"])
    }

    func testAlwaysIsNotOfferedForCommands() {
        XCTAssertFalse(ComputerApproval(id: "1", tool: "run_shell", summary: "", arguments_json: "").canAllowAlways)
        XCTAssertTrue(ComputerApproval(id: "1", tool: "web_search", summary: "", arguments_json: "").canAllowAlways)
    }

    func testStagedEditDecodesWithAndWithoutContent() throws {
        let base = #""id":"e","kind":"edit","path":"a","new_path":null,"summary":"","diff":"","added_lines":1,"removed_lines":0,"status":"pending""#
        let older = try JSONDecoder().decode(ComputerStagedEdit.self, from: Data("{\(base)}".utf8))
        XCTAssertNil(older.new_content)
        let full = try JSONDecoder().decode(ComputerStagedEdit.self, from: Data(#"{\#(base),"old_content":null,"new_content":"x","cells":[]}"#.utf8))
        XCTAssertNil(full.old_content)
        XCTAssertEqual(full.new_content, "x")
    }
}
