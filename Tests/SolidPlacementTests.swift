import SceneKit
import simd
import XCTest
@testable import KeelMobile

@MainActor
final class SolidPlacementTests: XCTestCase {
    func testRoomBoxLandsAtRealScaleAndMovesWithoutLeavingCopies() throws {
        // A rotated table in the scan. The new session uses its own origin.
        var transform = matrix_identity_float4x4
        transform.columns.0 = SIMD4<Float>(0, 0, 1, 0)
        transform.columns.2 = SIMD4<Float>(-1, 0, 0, 0)
        transform.columns.3 = SIMD4<Float>(8, 0.4, -5, 1)
        let table = RoomMeasurements.Element.scan(kind: "table", dimensions: SIMD3<Float>(1.5, 0.8, 0.7),
                                                   transform: transform, confidence: "medium")
        let room = try RoomMeasurements(elements: [table])
        XCTAssertEqual(table.angle, 90, accuracy: 0.001)
        XCTAssertTrue(room.attachment().extractedText.contains("table,1.500,0.800,0.700,8.000,0.400,-5.000,90.000,medium"))
        let design = try XCTUnwrap(table.previewDesign)
        try verifyPlacement(design, metres: SIMD3<Float>(1.5, 0.8, 0.7))
    }

    func testEditedOffsetPartRestsOnItsBase() throws {
        let design = try SolidDesign.parse(#"{"parts":[{"shape":"box","size":[120,30,50],"center":[150,-320,74]}]}"#)
        try verifyPlacement(design, metres: SIMD3<Float>(0.12, 0.03, 0.05))
    }

    private func verifyPlacement(_ design: SolidDesign, metres: SIMD3<Float>) throws {
        let scene = SCNScene()
        let placement = SolidPlacementNode(mesh: try design.build().mesh)
        XCTAssertTrue(scene.rootNode.childNodes.isEmpty)
        for hit in [SIMD3<Float>(1, 0, -2), SIMD3<Float>(-0.7, 0.85, 2.4)] {
            placement.place(at: hit, in: scene)
            XCTAssertEqual(scene.rootNode.childNodes.count, 1)
            let node = try XCTUnwrap(scene.rootNode.childNodes.first?.childNodes.first)
            let bounds = try XCTUnwrap(node.geometry).boundingBox
            let low = node.simdConvertPosition(SIMD3<Float>(bounds.min.x, bounds.min.y, bounds.min.z), to: nil)
            let high = node.simdConvertPosition(SIMD3<Float>(bounds.max.x, bounds.max.y, bounds.max.z), to: nil)
            for axis in 0..<3 {
                XCTAssertEqual(high[axis] - low[axis], metres[axis], accuracy: 0.00001)
            }
            XCTAssertEqual((low.x + high.x) / 2, hit.x, accuracy: 0.00001)
            XCTAssertEqual(low.y, hit.y, accuracy: 0.00001)
            XCTAssertEqual((low.z + high.z) / 2, hit.z, accuracy: 0.00001)
            print("SceneKit placement in metres: hit \(hit), lower \(low), upper \(high)")
        }
    }
}
