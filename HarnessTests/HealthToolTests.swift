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

    func testSleepFromTwoDevicesCountsOnceAndOnTheDayItEnds() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Helsinki"))
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)))
        }
        func slept(_ from: Date, _ to: Date) -> DateInterval { DateInterval(start: from, end: to) }
        // The phone stores one block. The Watch stores stages, one ending before midnight,
        // and starts and ends a little apart from the phone.
        let phone = slept(try at(5, 23), try at(6, 7))
        let watch = [slept(try at(6, 3), try at(6, 7, 30)), slept(try at(5, 22, 30), try at(5, 23, 30)),
                     slept(try at(5, 23, 30), try at(6, 2))]
        XCTAssertEqual(HealthTool.sleepHoursByDay([phone] + watch, calendar: calendar), ["2026-12-06": 9])
        // Without the phone, the hour awake is not counted and the early stage still joins its night.
        XCTAssertEqual(HealthTool.sleepHoursByDay(watch, calendar: calendar), ["2026-12-06": 8])
        // An afternoon nap belongs to its own day. A broken day-long sample is ignored.
        XCTAssertEqual(HealthTool.sleepHoursByDay([slept(try at(6, 14), try at(6, 15)), slept(try at(1, 0), try at(3, 0))],
                                                  calendar: calendar), ["2026-12-06": 1])
        XCTAssertEqual(HealthTool.sleepHoursByDay([], calendar: calendar), [:])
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
