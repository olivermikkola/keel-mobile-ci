import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class WeatherToolTests: XCTestCase {
    func testArgumentsValidation() throws {
        let basic = try WeatherTool.arguments(["location": "  Helsinki  "])
        XCTAssertEqual(basic.location, "Helsinki")
        XCTAssertEqual(basic.days, WeatherTool.defaultDays)

        let seven = try WeatherTool.arguments(["location": "Turku", "days": "7"])
        XCTAssertEqual(seven.days, 7)

        XCTAssertEqual(try WeatherTool.arguments(["location": "Europe/Helsinki"]).location, "Helsinki")
        XCTAssertEqual(try WeatherTool.arguments(["location": "America/New_York"]).location, "New York")
        XCTAssertEqual(try WeatherTool.arguments(["location": "America/Argentina/Buenos_Aires"]).location, "Buenos Aires")

        XCTAssertThrowsError(try WeatherTool.arguments(["location": ""])) {
            XCTAssertEqual($0 as? WeatherTool.Problem, .location)
        }
        XCTAssertThrowsError(try WeatherTool.arguments(["location": "Turku", "days": "8"])) {
            XCTAssertEqual($0 as? WeatherTool.Problem, .days)
        }
        XCTAssertThrowsError(try WeatherTool.arguments(["location": "Turku", "extra": "1"])) {
            XCTAssertEqual($0 as? WeatherTool.Problem, .badArguments)
        }
    }

    func testGeocodingForecastParsingAndRendering() throws {
        let geoJSON = Data(#"""
        {"results":[{"name":"Helsinki","admin1":"Uusimaa","country":"Finland","latitude":60.1699,"longitude":24.9384}]}
        """#.utf8)
        let place = try WeatherTool.parsePlace(from: geoJSON, status: 200, query: "Helsinki")
        XCTAssertEqual(place.displayName, "Helsinki, Uusimaa, Finland")

        let req = WeatherTool.forecastRequest(place: place, days: 2)
        XCTAssertEqual(req.url?.host, "api.open-meteo.com")
        XCTAssertFalse(req.httpShouldHandleCookies)

        let wxJSON = Data(#"""
        {
          "current": {
            "temperature_2m": -2.4,
            "apparent_temperature": -6.1,
            "weather_code": 71,
            "wind_speed_10m": 14.2,
            "precipitation": 0.4
          },
          "daily": {
            "time": ["2026-12-06", "2026-12-07"],
            "weather_code": [71, 2],
            "temperature_2m_max": [-1.0, 1.5],
            "temperature_2m_min": [-5.2, -3.0],
            "precipitation_probability_max": [80, 20]
          }
        }
        """#.utf8)
        let forecast = try WeatherTool.parseForecast(from: wxJSON, status: 200)
        let rendered = WeatherTool.render(place: place, forecast: forecast)
        XCTAssertTrue(rendered.contains("Helsinki, Uusimaa, Finland"))
        XCTAssertTrue(rendered.contains("-2°C (28°F)"))
        XCTAssertTrue(rendered.contains("Snow"))
        XCTAssertTrue(rendered.contains("precip 80%"))
        XCTAssertLessThanOrEqual(rendered.utf8.count, WeatherTool.textLimit)
    }

    func testNotFoundAndSchemaAndRegistry() throws {
        XCTAssertThrowsError(try WeatherTool.parsePlace(from: Data("{}".utf8), status: 200, query: "Nowhere")) {
            XCTAssertEqual($0 as? WeatherTool.Problem, .notFound("Nowhere"))
        }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(WeatherTool.tool.utf8)) as? [String: Any])
        let function = try XCTUnwrap(object["function"] as? [String: Any])
        XCTAssertEqual(function["name"] as? String, WeatherTool.name)
        XCTAssertTrue(ToolRegistry.isAllowedToolName(WeatherTool.name))
        XCTAssertEqual(ToolRegistry.safety(for: WeatherTool.name), .approvalRequired)
        XCTAssertEqual(TurnTaint.effect(ofTool: WeatherTool.name), TurnTaint(outsideText: true))
        XCTAssertTrue(WeatherTool.isMentioned(in: "Do I need a jacket in Helsinki today?"))
        XCTAssertFalse(WeatherTool.isMentioned(in: "Draft a thank-you note."))
    }
}
