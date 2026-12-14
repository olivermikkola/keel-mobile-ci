import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class RoomMeasurementsTests: XCTestCase {
    func testRotatedBoundsAndOfflineAttachment() throws {
        let wall = RoomMeasurements.Element(kind: "wall", width: 4, height: 2.5, depth: 0,
            x: 1, y: 1.25, z: 2, angle: 90, confidence: "high")
        let room = try RoomMeasurements(elements: [wall])
        let points = wall.footprint
        XCTAssertEqual(points.map(\.x).max()!, 1, accuracy: 1e-8)
        XCTAssertEqual(points.map(\.z).max()!, 4, accuracy: 1e-8)
        XCTAssertEqual(points.map(\.z).min()!, 0, accuracy: 1e-8)
        let file = room.attachment()
        XCTAssertTrue(file.filename.hasSuffix(".csv"))
        XCTAssertNil(file.imageID)
        XCTAssertEqual(file.byteSize, file.extractedText.utf8.count)
        XCTAssertTrue(file.extractedText.contains("wall,4.000,2.500"))
        XCTAssertTrue(file.extractedText.contains("estimated_width_m"))
        XCTAssertFalse(file.extractedText.contains("UUID"))
        XCTAssertNotEqual(file.filename, room.attachment().filename)
    }

    func testRejectsBrokenScansAndOversizeInput() throws {
        XCTAssertThrowsError(try RoomMeasurements(elements: []))
        let invalid = RoomMeasurements.Element(kind: "door", width: .infinity, height: 2, depth: 0,
            x: 0, y: 1, z: 0, angle: 0, confidence: "low")
        XCTAssertThrowsError(try RoomMeasurements(elements: [invalid]))
        let wall = RoomMeasurements.Element(kind: "wall", width: 3, height: 2, depth: 0,
            x: 0, y: 1, z: 0, angle: 0, confidence: "low")
        XCTAssertThrowsError(try RoomMeasurements(elements: Array(repeating: wall, count: 257)))
    }
}
