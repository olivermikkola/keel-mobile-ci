import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class MapsToolTests: XCTestCase {
    func testArgumentsValidation() throws {
        let basic = try MapsTool.arguments(["query": "  coffee shops in Turku  "])
        XCTAssertEqual(basic.query, "coffee shops in Turku")
        XCTAssertEqual(basic.count, MapsTool.defaultResults)

        let three = try MapsTool.arguments(["query": "pharmacies", "count": "3"])
        XCTAssertEqual(three.count, 3)

        XCTAssertThrowsError(try MapsTool.arguments(["query": ""])) {
            XCTAssertEqual($0 as? MapsTool.Problem, .query)
        }
        XCTAssertThrowsError(try MapsTool.arguments(["query": "cafe", "count": "9"])) {
            XCTAssertEqual($0 as? MapsTool.Problem, .count)
        }
        XCTAssertThrowsError(try MapsTool.arguments(["query": "cafe", "region": "fi"])) {
            XCTAssertEqual($0 as? MapsTool.Problem, .badArguments)
        }
    }

    func testFormatAndAppleMapsLinks() {
        let place = MapsTool.Place(
            name: "Café Art",
            category: "Cafe",
            address: "Läntinen Rantakatu 5, Turku",
            phone: "+358 2 231 5955",
            website: URL(string: "https://cafeart.fi")!,
            latitude: 60.4518,
            longitude: 22.2666
        )
        let output = MapsTool.format([place], query: "cafe turku")
        XCTAssertTrue(output.contains("1. Café Art (Cafe)"))
        XCTAssertTrue(output.contains("Läntinen Rantakatu 5, Turku"))
        XCTAssertTrue(output.contains("https://cafeart.fi"))
        XCTAssertTrue(output.contains("https://maps.apple.com/"))
        XCTAssertEqual(MapsTool.format([], query: "nothing"), "No places found on Apple Maps for \"nothing\".")
    }

    func testSchemaRegistryAndMentionDetection() throws {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(MapsTool.tool.utf8)) as? [String: Any])
        let function = try XCTUnwrap(object["function"] as? [String: Any])
        XCTAssertEqual(function["name"] as? String, MapsTool.name)
        XCTAssertTrue(ToolRegistry.isAllowedToolName(MapsTool.name))
        XCTAssertEqual(ToolRegistry.safety(for: MapsTool.name), .approvalRequired)
        XCTAssertEqual(TurnTaint.effect(ofTool: MapsTool.name), TurnTaint(outsideText: true))
        XCTAssertTrue(MapsTool.isMentioned(in: "Find good restaurants in Turku"))
        XCTAssertFalse(MapsTool.isMentioned(in: "Summarize this paragraph."))
    }
}
