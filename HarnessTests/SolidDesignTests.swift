import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class SolidDesignTests: XCTestCase {
    func testCutAndResizeProduceDifferentWatertightSTLs() throws {
        var design = try SolidDesign.parse(SolidDesign.example)
        let first = try design.build()
        XCTAssertTrue(first.mesh.isWatertight)
        XCTAssertEqual(first.mesh.bounds.size.x, 100, accuracy: 0.001)
        XCTAssertEqual(first.mesh.signedVolume, 100*12*60 - Double.pi*100*12, accuracy: 30)
        let data = first.stl
        let count = data[80..<84].enumerated().reduce(0) { $0 + (Int($1.element) << (8 * $1.offset)) }
        let limits = stride(from: 84, to: data.count, by: 50).flatMap { face in
            [20, 32, 44].map { offset in
                data.withUnsafeBytes { Float(bitPattern: UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: face + offset, as: UInt32.self))) }
            }
        }
        XCTAssertEqual(limits.min() ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(limits.max() ?? -1, 12, accuracy: 0.001)
        XCTAssertGreaterThan(count, 20)
        XCTAssertEqual(data.count, 84 + 50 * count)
        design.parts[0].size[0] = 125
        let rebuilt = try SolidDesign.parse(design.json()).build()
        XCTAssertEqual(rebuilt.mesh.bounds.size.x, 125, accuracy: 0.001)
        XCTAssertNotEqual(rebuilt.stl, data)
    }

    func testRotatingExampleUsesTheInteractiveViewer() {
        let prompt = "Make a rotating 3D model of a torus knot"
        XCTAssertTrue(SolidDesign.guidance(for: prompt).isEmpty)
        XCTAssertTrue(InteractivePage.guidance(for: prompt).contains("THREE"))
        XCTAssertTrue(SolidDesign.guidance(for: "Design a rotating 3D model for STL export").contains(".cad.json"))
    }

    func testRejectsInvalidOrUnboundedModels() {
        XCTAssertTrue(SolidDesign.guidance(for: "write about education in the academy").isEmpty)
        XCTAssertTrue(SolidDesign.guidance(for: "What is CAD?").isEmpty)
        XCTAssertTrue(SolidDesign.guidance(for: "Explain parametric equations").isEmpty)
        XCTAssertTrue(SolidDesign.guidance(for: "Make an editable 3D model of a table").contains(".cad.json"))
        for value in ["{}", #"{"units":"inch","parts":[{"shape":"sphere","size":[3]}]}"#,
                      #"{"parts":[{"shape":"sphere","size":[1],"subtract":true}]}"#, #"{"parts":[]}"#, #"{"parts":[{"shape":"box","size":[2,-1,4]}]}"#,
                      #"{"parts":[{"shape":"cylinder","size":[3,4],"cut":true}]}"#,
                      #"{"parts":[{"shape":"sphere","size":[1e16]}]}"#,
                      #"{"parts":[{"shape":"box","size":[4,4,4],"center":[0]}]}"#] {
            XCTAssertThrowsError(try SolidDesign.parse(value))
        }
    }

    func testMeasuredObjectConvertsMetresToMillimetresExactlyOnce() throws {
        let design = try XCTUnwrap(SolidDesign.measuredBox(width: 1.5, height: 0.8, depth: 0.7))
        let mesh = try design.build().mesh
        XCTAssertEqual(mesh.bounds.size.x, 1500, accuracy: 0.001)
        XCTAssertEqual(mesh.bounds.size.y, 800, accuracy: 0.001)
        XCTAssertEqual(mesh.bounds.size.z, 700, accuracy: 0.001)
        XCTAssertNil(SolidDesign.measuredBox(width: 2, height: 3, depth: 0))
        XCTAssertNil(SolidDesign.measuredBox(width: 6, height: 3, depth: 1))
        XCTAssertNil(SolidDesign.measuredBox(width: .nan, height: 3, depth: 1))
    }

    func testPreviewShowsMaterialButLeavesTheCenterOfTheThroughHoleOpen() throws {
        let model = try SolidDesign.parse(SolidDesign.example).build()
        let top = try XCTUnwrap(model.raster.draw(side: 200, yaw: 0, pitch: .pi / 2, zoom: 1))
        XCTAssertEqual(top.rgba[(100*200 + 100)*4 + 3], 0)
        XCTAssertEqual(top.rgba[(100*200 + 140)*4 + 3], 255)
        let side = try XCTUnwrap(model.raster.draw(side: 200, yaw: 0.3, pitch: 0, zoom: 1))
        XCTAssertNotEqual(top.rgba, side.rgba)
        XCTAssertEqual(side.rgba[(100*200 + 100)*4 + 3], 255)
        XCTAssertNil(model.raster.draw(side: 5000, yaw: 0, pitch: 0, zoom: 1))
    }

    func testUnionAndRotation() throws {
        let design = try SolidDesign.parse(#"{"parts":[{"shape":"box","size":[20,10,10],"rotation":[0,0,90]},{"shape":"box","size":[10,20,10],"center":[0,10,0]}]}"#)
        let solid = try design.build()
        XCTAssertEqual(solid.mesh.bounds.size.y, 30, accuracy: 0.001)
        XCTAssertEqual(solid.mesh.signedVolume, 3000, accuracy: 0.001)
    }
}
