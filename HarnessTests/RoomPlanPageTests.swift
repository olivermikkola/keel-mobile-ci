import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class RoomPlanPageTests: XCTestCase {
    private func scan() throws -> Attachment {
        try RoomMeasurements(elements: [
            .init(kind: "wall", width: 3.89, height: 2.83, depth: 0, x: -1, y: 1.415, z: 8, angle: 30, confidence: "high"),
            .init(kind: "table", width: 1.2, height: 0.52, depth: 0.68, x: 0, y: 0.26, z: 9, angle: 120, confidence: "medium")
        ]).attachment()
    }

    func testScanIsQueryableAndRestoresOldNames() throws {
        let file = try scan()
        let table = FileTables.tables(from: [(path: file.filename, text: file.extractedText)])
        let result = try SQLSandbox().run("SELECT kind FROM " + file.filename + " WHERE estimated_height_m > 2", tables: table)
        XCTAssertEqual(result.text, "kind\nwall\n1 row")
        let old = Attachment(filename: "Room-ABC12345.csv", mimeType: "text/csv", extractedText: file.extractedText, byteSize: file.byteSize)
        let parsed = try XCTUnwrap(RoomMeasurements.read(old))
        let prompt = AttachmentPromptFormatter.formatAttachment(old)
        XCTAssertTrue(prompt.contains("attachments/Room-ABC12345.csv"))
        XCTAssertTrue(prompt.contains("FROM Room_ABC12345"))
        XCTAssertTrue(parsed.summary.contains("2.83 m"))
        XCTAssertFalse(parsed.summary.contains("%"))
        XCTAssertTrue(parsed.summary.contains("1 table"))
        XCTAssertTrue(parsed.summary.contains("\n- Table · 1.20 × 0.68 × 0.52 m"))
        XCTAssertEqual(parsed.elements[1].angle, 120)
        XCTAssertEqual(parsed.elements[1].depth, 0.68)
        XCTAssertTrue(parsed.planHTML.contains("1.2,0.52,0.68"))
    }

    func testRejectsWrongSchemaAndUnsafeValues() throws {
        let file = try scan()
        for bad in ["kind,width\ntable,5", file.extractedText + "oops", file.extractedText.replacingOccurrences(of: "1.200", with: "nan"),
                    file.extractedText.replacingOccurrences(of: "table", with: "</script>")] {
            XCTAssertNil(RoomMeasurements.read(.init(filename: file.filename, mimeType: file.mimeType, extractedText: bad, byteSize: bad.utf8.count)))
        }
    }

    func testRoutesOnlyMeasurementOrFloorPlanRequests() {
        XCTAssertEqual(RoomMeasurements.intent("What can you tell me based on the measurements?"), .summary)
        XCTAssertEqual(RoomMeasurements.intent("Somehow like drag it or I don't know"), .plan)
        XCTAssertEqual(RoomMeasurements.intent("Make an interactive HTML floor plan of my room using the actual measurements"), .html)
        for query in ["Can a 230 cm sofa fit?", "Don't draw a floor plan", "What is drag and drop?", "Make an HTML chart of sales", "What should I buy for my room?", "Explain floor plans"] {
            XCTAssertNil(RoomMeasurements.intent(query), query)
        }
    }
}
