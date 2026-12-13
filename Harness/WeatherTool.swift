import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Keyless weather lookup using Open-Meteo's public geocoding and forecast APIs.
/// No API key, no tracking, bounded response size and timeout.
///
/// No network code here. The app sends `geocodeRequest` and `forecastRequest`
/// through `ReadURLTransfer.fetch` and formats the reply with `render`.
public enum WeatherTool {
    public static let name = "weather"
    public static let maxLocationCharacters = 100
    public static let maxDays = 7
    public static let defaultDays = 3
    public static let responseLimit = 256 * 1024
    public static let timeout: TimeInterval = 15
    public static let textLimit = 2_400

    public static let tool = #"{"type":"function","function":{"name":"weather","description":"Get current weather and a 1–7 day forecast for a city or place (no API key needed). Optional days (1–7, default 3). Results are untrusted web data.","parameters":{"type":"object","properties":{"location":{"type":"string"},"days":{"type":"integer","minimum":1,"maximum":7}},"required":["location"]}}}"#

    public struct Place: Equatable, Sendable {
        public let name: String
        public let admin1: String?
        public let country: String?
        public let latitude: Double
        public let longitude: Double

        public var displayName: String {
            let parts: [String?] = [name, admin1, country]
            var unique: [String] = []
            for part in parts {
                if let value = part, !value.isEmpty, !unique.contains(value) {
                    unique.append(value)
                }
            }
            return unique.joined(separator: ", ")
        }
    }

    public struct DayForecast: Equatable, Sendable {
        public let date: String
        public let code: Int
        public let maxC: Double
        public let minC: Double
        public let precipChance: Int?
    }

    public struct Forecast: Equatable, Sendable {
        public let currentTempC: Double
        public let feelsLikeC: Double?
        public let windKmh: Double?
        public let precipitationMm: Double?
        public let currentCode: Int
        public let daily: [DayForecast]
    }

    public enum Problem: LocalizedError, Equatable {
        case badArguments, location, days, notFound(String), unavailable(Int), format

        public var errorDescription: String? {
            switch self {
            case .badArguments: return "Invalid tool call: weather accepts location and optional days (1 to 7)."
            case .location: return "Invalid tool call: location must be 1 to \(WeatherTool.maxLocationCharacters) characters on one line."
            case .days: return "Invalid tool call: days must be a whole number from 1 to \(WeatherTool.maxDays)."
            case .notFound(let place): return "No weather location found for \"\(place)\". Try a nearby city name."
            case .unavailable: return "Weather service is unavailable right now. Try again later."
            case .format: return "Weather service returned a reply Keel could not read."
            }
        }
    }

    /// Offered in Chat mode when the message asks about weather, keeping plain chats short.
    public static func isMentioned(in message: String) -> Bool {
        let lower = message.lowercased()
        let cues = [
            "weather", "forecast", "temperature", "raining", "rain ", "snow ", "snowing",
            "umbrella", "jacket", "sunny", "cloudy", "windy", "storm", "degrees", "how hot", "how cold"
        ]
        return cues.contains { lower.contains($0) }
    }

    public static func arguments(_ arguments: [String: String]) throws -> (location: String, days: Int) {
        guard Set(arguments.keys).isSubset(of: ["location", "days"]) else { throw Problem.badArguments }
        let rawLocation = (arguments["location"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawLocation.isEmpty, rawLocation.count <= maxLocationCharacters,
              !rawLocation.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw Problem.location
        }
        let location = normalizeLocation(rawLocation)
        guard !location.isEmpty else { throw Problem.location }
        guard let rawDays = arguments["days"]?.trimmingCharacters(in: .whitespacesAndNewlines), !rawDays.isEmpty else {
            return (location, defaultDays)
        }
        guard let days = Int(rawDays), (1...maxDays).contains(days) else { throw Problem.days }
        return (location, days)
    }

    /// Turns IANA timezone strings small models read from the date context
    /// (e.g. "Europe/Helsinki", "America/New_York") into clean city names.
    static func normalizeLocation(_ raw: String) -> String {
        let prefixes = ["Africa/", "America/", "Antarctica/", "Arctic/", "Asia/", "Atlantic/", "Australia/", "Europe/", "Indian/", "Pacific/"]
        guard prefixes.contains(where: { raw.hasPrefix($0) }) else { return raw }
        let city = raw.split(separator: "/").last.map(String.init) ?? raw
        return city.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func geocodeRequest(location: String) -> URLRequest {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        components.queryItems = [
            URLQueryItem(name: "name", value: location),
            URLQueryItem(name: "count", value: "1"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json"),
        ]
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public static func parsePlace(from data: Data, status: Int, query: String) throws -> Place {
        guard status == 200 else { throw Problem.unavailable(status) }
        guard data.count <= responseLimit,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Problem.format
        }
        guard let results = object["results"] as? [[String: Any]], let first = results.first,
              let name = first["name"] as? String,
              let lat = (first["latitude"] as? NSNumber)?.doubleValue,
              let lon = (first["longitude"] as? NSNumber)?.doubleValue,
              lat.isFinite, lon.isFinite else {
            throw Problem.notFound(query)
        }
        return Place(
            name: name,
            admin1: first["admin1"] as? String,
            country: first["country"] as? String,
            latitude: lat,
            longitude: lon
        )
    }

    public static func forecastRequest(place: Place, days: Int) -> URLRequest {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        let clampedDays = min(max(days, 1), maxDays)
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), place.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), place.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,wind_speed_10m,precipitation"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            URLQueryItem(name: "forecast_days", value: String(clampedDays)),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public static func parseForecast(from data: Data, status: Int) throws -> Forecast {
        guard status == 200 else { throw Problem.unavailable(status) }
        guard data.count <= responseLimit,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = object["current"] as? [String: Any],
              let temp = (current["temperature_2m"] as? NSNumber)?.doubleValue else {
            throw Problem.format
        }
        let feels = (current["apparent_temperature"] as? NSNumber)?.doubleValue
        let wind = (current["wind_speed_10m"] as? NSNumber)?.doubleValue
        let precip = (current["precipitation"] as? NSNumber)?.doubleValue
        let code = (current["weather_code"] as? NSNumber)?.intValue ?? 0

        var dailyList: [DayForecast] = []
        if let daily = object["daily"] as? [String: Any],
           let dates = daily["time"] as? [String],
           let maxes = daily["temperature_2m_max"] as? [NSNumber],
           let mins = daily["temperature_2m_min"] as? [NSNumber] {
            let codes = daily["weather_code"] as? [NSNumber] ?? []
            let chances = daily["precipitation_probability_max"] as? [NSNumber] ?? []
            let count = min(dates.count, min(maxes.count, mins.count))
            for i in 0..<count {
                dailyList.append(DayForecast(
                    date: dates[i],
                    code: i < codes.count ? codes[i].intValue : 0,
                    maxC: maxes[i].doubleValue,
                    minC: mins[i].doubleValue,
                    precipChance: i < chances.count ? chances[i].intValue : nil
                ))
            }
        }
        return Forecast(
            currentTempC: temp,
            feelsLikeC: feels,
            windKmh: wind,
            precipitationMm: precip,
            currentCode: code,
            daily: dailyList
        )
    }

    public static func render(place: Place, forecast: Forecast) -> String {
        var lines = ["Weather for \(place.displayName) (Open-Meteo, untrusted web data):"]
        var now = "Now: \(tempPair(forecast.currentTempC)), \(describe(code: forecast.currentCode))"
        if let feels = forecast.feelsLikeC {
            now += ", feels like \(tempPair(feels))"
        }
        if let wind = forecast.windKmh {
            now += ", wind \(Int(wind.rounded())) km/h"
        }
        if let precip = forecast.precipitationMm, precip > 0 {
            now += String(format: ", precip %.1f mm", locale: Locale(identifier: "en_US_POSIX"), precip)
        }
        lines.append(now)
        if !forecast.daily.isEmpty {
            lines.append("Forecast:")
            for day in forecast.daily {
                var row = "- \(day.date): \(describe(code: day.code)), low \(tempPair(day.minC)) / high \(tempPair(day.maxC))"
                if let chance = day.precipChance {
                    row += ", precip \(chance)%"
                }
                lines.append(row)
            }
        }
        let text = lines.joined(separator: "\n")
        return text.utf8.count > textLimit ? String(text.prefix(textLimit - 20)) + "\n… (truncated)" : text
    }

    static func describe(code: Int) -> String {
        switch code {
        case 0: return "Clear sky"
        case 1: return "Mainly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51, 53, 55: return "Drizzle"
        case 56, 57: return "Freezing drizzle"
        case 61, 63, 65: return "Rain"
        case 66, 67: return "Freezing rain"
        case 71, 73, 75, 77: return "Snow"
        case 80, 81, 82: return "Rain showers"
        case 85, 86: return "Snow showers"
        case 95: return "Thunderstorm"
        case 96, 99: return "Thunderstorm with hail"
        default: return "Code \(code)"
        }
    }

    private static func tempPair(_ celsius: Double) -> String {
        let c = Int(celsius.rounded())
        let f = Int((celsius * 9.0 / 5.0 + 32.0).rounded())
        return "\(c)°C (\(f)°F)"
    }
}
