import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class FileExportTests: XCTestCase {
    func testEachChoiceSaysWhatComesOut() {
        XCTAssertEqual(FileExport.fileLabel(for: "site/index.html"), "Web page (.html)")
        XCTAssertEqual(FileExport.copyLabel(for: "site/index.html"), "Copy the code")
        XCTAssertEqual(FileExport.fileLabel(for: "Budget.CSV"), "Table (.csv)")
        XCTAssertEqual(FileExport.copyLabel(for: "Budget.CSV"), "Copy the text")
        XCTAssertEqual(FileExport.fileLabel(for: "notes.md"), "Document (.md)")
        XCTAssertEqual(FileExport.fileLabel(for: "README"), "File")
    }
}
