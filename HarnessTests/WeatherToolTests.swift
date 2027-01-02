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

    func testNullPrecipitationProbabilityDoesNotDropDailyForecast() throws {
        let json = Data(#"""
        {
          "current": { "temperature_2m": 5.0, "weather_code": 1 },
          "daily": {
            "time": ["2026-12-06", "2026-12-07"],
            "weather_code": [1, 3],
            "temperature_2m_max": [6.0, 4.0],
            "temperature_2m_min": [1.0, 0.0],
            "precipitation_probability_max": [30, null]
          }
        }
        """#.utf8)
        let forecast = try WeatherTool.parseForecast(from: json, status: 200)
        XCTAssertEqual(forecast.daily.count, 2)
        XCTAssertEqual(forecast.daily[0].precipChance, 30)
        XCTAssertNil(forecast.daily[1].precipChance)
    }

    func testGeocodingRanksMajorPlacesAndHonorsCityCountryQualifiers() throws {
        // Comma-qualified query splits city for Open-Meteo while keeping count=5.
        let req = WeatherTool.geocodeRequest(location: "Turku, Finland")
        let items = URLComponents(url: try XCTUnwrap(req.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "name" })?.value, "Turku")
        XCTAssertEqual(items.first(where: { $0.name == "count" })?.value, "5")

        // Unqualified "Turkey" prefers the country/major place over tiny Turkey, Texas (pop 317).
        let turkeyJSON = Data(#"""
        {"results":[
          {"name":"Turkey","admin1":"Texas","country":"United States","country_code":"US","feature_code":"PPL","population":317,"latitude":34.394,"longitude":-100.893},
          {"name":"Turkey","country":"Türkiye","country_code":"TR","feature_code":"PCLI","population":85300000,"latitude":39.0,"longitude":35.0}
        ]}
        """#.utf8)
        let turkey = try WeatherTool.parsePlace(from: turkeyJSON, status: 200, query: "Turkey")
        XCTAssertEqual(turkey.country, "Türkiye")

        // Explicit qualifier ("Paris, Texas") beats higher-population Paris, France.
        let parisJSON = Data(#"""
        {"results":[
          {"name":"Paris","admin1":"Île-de-France","country":"France","country_code":"FR","feature_code":"PPLC","population":2138551,"latitude":48.8566,"longitude":2.3522},
          {"name":"Paris","admin1":"Texas","country":"United States","country_code":"US","feature_code":"PPLA2","population":24476,"latitude":33.6609,"longitude":-95.5555}
        ]}
        """#.utf8)
        let parisTX = try WeatherTool.parsePlace(from: parisJSON, status: 200, query: "Paris, Texas")
        XCTAssertEqual(parisTX.displayName, "Paris, Texas, United States")
        let parisDefault = try WeatherTool.parsePlace(from: parisJSON, status: 200, query: "Paris")
        XCTAssertEqual(parisDefault.displayName, "Paris, Île-de-France, France")
    }
}
