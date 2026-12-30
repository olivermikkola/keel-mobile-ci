import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class OpenToolCallTests: XCTestCase {
    func testACallCutInTheMiddleIsOpen() {
        let cut = "I'll write the page.\n<tool_call>\n<function=create_file>\n<parameter=path>\nindex.html\n</parameter>\n<parameter=content>\n<!DOCTYPE html>\n<html><body><div class=\"hero\">"
        XCTAssertTrue(ToolCallText.hasOpenCall(cut))
        XCTAssertTrue(ToolCallText.hasOpenCall("<function=shell>\n<parameter=command>\ncat > a.txt"))
        XCTAssertTrue(ToolCallText.hasOpenCall("<function name=\"create_file\"><param name=\"path\">a.html</param>"))
        XCTAssertTrue(ToolCallText.hasOpenCall("<|tool_call_start|>[create_file(path=\"a.html\""))
    }

    func testFinishedCallsAndPlainTextAreNotOpen() {
        XCTAssertFalse(ToolCallText.hasOpenCall("Here is the plan for your page."))
        XCTAssertFalse(ToolCallText.hasOpenCall("<tool_call>\n<function=list_files>\n<parameter=path>\n.\n</parameter>\n</function>\n</tool_call>"))
        XCTAssertFalse(ToolCallText.hasOpenCall("<function=list_files>\n<parameter=path>\n.\n</parameter>\n</function>"),
                       "a bare call closed with </function> is complete")
        XCTAssertFalse(ToolCallText.hasOpenCall("<|tool_call_start|>[list_files(path=\".\")]<|tool_call_end|>"))
    }

    /// A call written inside a thought is not a call.
    func testOnlyTextAfterTheThoughtCounts() {
        XCTAssertFalse(ToolCallText.hasOpenCall("Maybe <tool_call><function=create_file> then\n</think>\n\nDone."))
        XCTAssertTrue(ToolCallText.hasOpenCall("Plan.\n</think>\n\n<tool_call>\n<function=create_file>\n<parameter=content>\n<html>"))
    }

    /// Two calls, the second one cut.
    func testTheLastCallDecides() {
        let text = "<tool_call>\n<function=list_files>\n</function>\n</tool_call>\n<tool_call>\n<function=create_file>\n<parameter=content>\nabc"
        XCTAssertTrue(ToolCallText.hasOpenCall(text))
    }
}
