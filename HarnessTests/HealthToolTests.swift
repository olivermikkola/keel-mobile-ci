import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class HealthToolTests: XCTestCase {
    func testDaysValidation() throws {
        XCTAssertEqual(try HealthTool.days([:]), HealthTool.defaultDays)
        XCTAssertEqual(try HealthTool.days(["days": "1"]), 1)
        XCTAssertEqual(try HealthTool.days(["days": " 14 "]), 14)

        XCTAssertThrowsError(try HealthTool.days(["days": "0"])) {
            XCTAssertEqual($0 as? HealthTool.Problem, .invalidDays)
        }
        XCTAssertThrowsError(try HealthTool.days(["days": "15"])) {
            XCTAssertEqual($0 as? HealthTool.Problem, .invalidDays)
        }
        XCTAssertThrowsError(try HealthTool.days(["extra": "1"])) {
            XCTAssertEqual($0 as? HealthTool.Problem, .badArguments)
        }
    }

    func testFormatSummaryAndEmptyState() {
        let empty = HealthTool.format(HealthTool.Summary(days: 7))
        XCTAssertTrue(empty.contains("No Apple Health activity"))

        let summary = HealthTool.Summary(
            days: 2,
            daily: [
                .init(date: "2026-12-05", steps: 8200, activeCalories: 410, sleepHours: 7.5),
                .init(date: "2026-12-06", steps: 10400, activeCalories: 520, sleepHours: 8.0),
            ],
            workouts: [
                .init(date: "2026-12-06", activity: "Running", minutes: 35, calories: 380)
            ]
        )
        let rendered = HealthTool.format(summary)
        XCTAssertTrue(rendered.contains("18600 total"))
        XCTAssertTrue(rendered.contains("avg 9300/day"))
        XCTAssertTrue(rendered.contains("7.8 h/night"))
        XCTAssertTrue(rendered.contains("Running, 35 min, 380 kcal"))
        XCTAssertLessThanOrEqual(rendered.count, HealthTool.maxOutputCharacters)
    }

    func testSchemaRegistryAndPrivateTaint() throws {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(HealthTool.tool.utf8)) as? [String: Any])
        let function = try XCTUnwrap(object["function"] as? [String: Any])
        XCTAssertEqual(function["name"] as? String, HealthTool.name)
        XCTAssertTrue(ToolRegistry.isAllowedToolName(HealthTool.name))
        XCTAssertEqual(ToolRegistry.safety(for: HealthTool.name), .readOnly)
        XCTAssertEqual(TurnTaint.effect(ofTool: HealthTool.name), TurnTaint(privateOrigins: [TurnTaint.phone]))
        XCTAssertTrue(ChatMode.chat.offers(HealthTool.name))
    }
}
