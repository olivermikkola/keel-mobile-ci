import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class PageCheckTests: XCTestCase {
    private let broken = "<!DOCTYPE html>\n<html><head><style>\nbody { color: red; }\n}\n</style></head>\n<body>Hi</body></html>"
    private let fixed = "<!DOCTYPE html>\n<html><head><style>\nbody { color: red; }\n</style></head>\n<body>Hi</body></html>"

    func testALoneExtraBracketIsRemoved() {
        XCTAssertEqual(PageCheck.mend(path: "index.html", text: broken), .init(text: fixed, line: 4, removed: "}"))
        XCTAssertNil(PageCheck.mend(path: "index.html", text: fixed), "A page without an error is left alone")
    }

    func testALineWithOtherTextOrASecondErrorIsNotTouched() {
        XCTAssertNil(PageCheck.mend(path: "a.css", text: "a { b: c; }\nd: e; }"))
        XCTAssertNil(PageCheck.mend(path: "a.css", text: "a { b: c; }\n}\n}"))
        XCTAssertNil(PageCheck.mend(path: "a.css", text: "a { b: c;"))
    }

    func testTheRepairNoteShowsTheLineAsItIs() throws {
        let note = try XCTUnwrap(PageCheck.repairNote(path: "index.html", text: broken))
        XCTAssertTrue(note.contains("line 4"), note)
        XCTAssertTrue(note.contains("body { color: red; }\n}\nFix only"), note)
        XCTAssertNil(PageCheck.repairNote(path: "index.html", text: fixed))
        XCTAssertNil(PageCheck.repairNote(path: "notes.md", text: "}"))
    }

    func testAPastedPageIsFoundInsideAMessage() throws {
        let message = "It doesn't run, can you find the problems\n```html\n\(broken)\n```\nthanks"
        XCTAssertEqual(PageCheck.page(in: message), broken)
        let finding = try XCTUnwrap(PageCheck.finding(in: message))
        XCTAssertTrue(finding.contains("extra `}` on line 4"), finding)
        XCTAssertNil(PageCheck.finding(in: "What does </html> mean?"))
        XCTAssertNil(PageCheck.finding(in: fixed))
    }

    #if canImport(JavaScriptCore)
    /// The bug in the page LFM3 wrote on Oliver's iPhone, 2026-12-26.
    func testAStrayBracketInAScriptIsLocatedAndRemoved() throws {
        let page = "<html><body>\n<script>\n\nfunction buildFAQ() {\n  return 1;\n}\nbuildFAQ();\n}\n\nconst done = true;\n</script>\n</body></html>"
        XCTAssertEqual(SyntaxCheck.inspect(path: "index.html", text: page)?.line, 8)
        let mended = try XCTUnwrap(PageCheck.mend(path: "index.html", text: page))
        XCTAssertEqual(mended.line, 8)
        XCTAssertEqual(mended.text, page.replacingOccurrences(of: "buildFAQ();\n}\n", with: "buildFAQ();\n"))
    }
    #endif
}
