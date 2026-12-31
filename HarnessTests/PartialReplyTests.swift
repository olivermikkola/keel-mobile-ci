import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class PartialReplyTests: XCTestCase {
    private let page = "<!DOCTYPE html>\n<html>\n<body>\n" + String(repeating: "<p>Coffee &amp; cake</p>\n", count: 12)

    func testAHalfWrittenFileIsRecoveredWithoutItsBrokenLastLine() throws {
        let output = "I'll build it.\n<tool_call>\n<function=create_file>\n<parameter=path>\nindex.html\n</parameter>\n<parameter=new_text>\n" + page + "<p>Hal"
        let partial = try XCTUnwrap(PartialReply(output: output, family: .lfm3, thinking: false))
        XCTAssertEqual(partial.text, output)
        let call = try XCTUnwrap(partial.openFile)
        XCTAssertEqual(call.name, "create_file")
        XCTAssertEqual(call.arguments["path"], "index.html")
        let text = try XCTUnwrap(call.arguments["new_text"])
        XCTAssertTrue(text.hasPrefix("<!DOCTYPE html>\n"))
        XCTAssertTrue(text.hasSuffix("<p>Coffee & cake</p>"), String(text.suffix(40)))
        // The planner takes it as any other new file.
        let workspace = try TaskWorkspace(path: ":memory:")
        try LocalFiles.prepare(workspace, key: "none", operations: [])
        XCTAssertEqual(try EditPlanner.plan(call, workspace: workspace, newFolders: true).kind, .create)
    }

    func testMiniCPMAndShellFormsAreRecovered() throws {
        let mini = "<function name=\"create_file\"><param name=\"path\">index.html</param><param name=\"new_text\">" + page
        XCTAssertEqual(PartialReply(output: mini, family: .miniCPM5, thinking: false)?.openFile?.arguments["path"], "index.html")
        // LFM3 on 2026-12-25.
        let shell = "<tool_call>\n<function=shell>\n<parameter=command>\ncat > /workspace/index.html <<'EOF'\n" + page
        let call = try XCTUnwrap(PartialReply(output: shell, family: .lfm3, thinking: false)?.openFile)
        XCTAssertEqual(call.arguments["path"], "index.html")
        XCTAssertTrue(call.arguments["new_text"]?.hasPrefix("<!DOCTYPE html>") == true)
    }

    func testOtherCallsAndTinyFilesMakeNoDraft() throws {
        let grep = "<tool_call>\n<function=shell>\n<parameter=command>\ngrep -rn " + String(repeating: "a", count: 300)
        XCTAssertNil(PartialReply(output: grep, family: .lfm3, thinking: false)?.openFile)
        let tiny = "<tool_call>\n<function=create_file>\n<parameter=path>\na.md\n</parameter>\n<parameter=new_text>\nHi\nthere"
        XCTAssertNil(PartialReply(output: tiny, family: .lfm3, thinking: false)?.openFile)
        let noPath = "<tool_call>\n<function=create_file>\n<parameter=path>\nindex"
        XCTAssertNil(PartialReply(output: noPath, family: .lfm3, thinking: false)?.openFile)
        XCTAssertNil(PartialReply(output: "```html\n" + page, family: .lfm3, thinking: false)?.openFile)
    }

    func testOnlyTextThatCanGoOnIsKept() {
        XCTAssertEqual(PartialReply(output: "Rockets work by", family: .lfm3, thinking: false)?.text, "Rockets work by")
        XCTAssertEqual(PartialReply(output: "Let me see.</think>\n\nRockets", family: .lfm3, thinking: true)?.text, "Rockets")
        XCTAssertNil(PartialReply(output: "Let me see", family: .lfm3, thinking: true))
        XCTAssertNil(PartialReply(output: "<think>Let me see", family: .bonsai, thinking: false))
        XCTAssertNil(PartialReply(output: " \n", family: .bonsai, thinking: false))
        XCTAssertNil(PartialReply(output: "<tool_call>\n<function=list_files>\n</function>\n</tool_call>", family: .bonsai, thinking: false))
        XCTAssertNil(PartialReply(output: String(repeating: "a", count: PartialReply.maxBytes + 1), family: .bonsai, thinking: false))
    }
}
