import Foundation

/// Apple Maps place search for the agent (`MKLocalSearch` in `Sources/MapsBridge.swift`).
/// No API key needed. Returns up to 5 places with name, category, address,
/// phone number, website and an Apple Maps link.
public enum MapsTool {
    public static let name = "maps_search"
    public static let maxQueryCharacters = 120
    public static let maxResults = 5
    public static let defaultResults = 5
    public static let maxOutputCharacters = 3_000

    public static let tool = #"{"type":"function","function":{"name":"maps_search","description":"Search Apple Maps for places, restaurants, shops, landmarks or addresses (up to 5). Returns name, address, phone, website and Apple Maps link. Optional count 1 to 5.","parameters":{"type":"object","properties":{"query":{"type":"string"},"count":{"type":"integer","minimum":1,"maximum":5}},"required":["query"]}}}"#

    public struct Place: Equatable, Sendable {
        public let name: String
        public let category: String?
        public let address: String?
        public let phone: String?
        public let website: URL?
        public let latitude: Double?
        public let longitude: Double?

        public init(
            name: String,
            category: String? = nil,
            address: String? = nil,
            phone: String? = nil,
            website: URL? = nil,
            latitude: Double? = nil,
            longitude: Double? = nil
        ) {
            self.name = name
            self.category = category
            self.address = address
            self.phone = phone
            self.website = website
            self.latitude = latitude
            self.longitude = longitude
        }

        public var appleMapsURL: URL? {
            var components = URLComponents(string: "https://maps.apple.com/")!
            var items = [URLQueryItem(name: "q", value: name)]
            if let lat = latitude, let lon = longitude, lat.isFinite, lon.isFinite {
                let ll = String(format: "%.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"), lat, lon)
                items.append(URLQueryItem(name: "ll", value: ll))
            }
            components.queryItems = items
            return components.url
        }
    }

    public enum Problem: LocalizedError, Equatable {
        case badArguments, query, count, unavailable

        public var errorDescription: String? {
            switch self {
            case .badArguments: return "Invalid tool call: maps_search accepts query and optional count (1 to 5)."
            case .query: return "Invalid tool call: query must be 1 to \(MapsTool.maxQueryCharacters) characters on one line."
            case .count: return "Invalid tool call: count must be a whole number from 1 to \(MapsTool.maxResults)."
            case .unavailable: return "Apple Maps search is unavailable right now. Try again later."
            }
        }
    }

    /// Offered in Chat mode when the user asks about places, restaurants, or directions.
    public static func isMentioned(in message: String) -> Bool {
        let lower = message.lowercased()
        let cues = [
            "maps", "directions", "nearby", "near me", "restaurant", "restaurants",
            "cafe", "café", "coffee shop", "hotel", "pharmacy", "hospital", "supermarket",
            "address of", "where is ", "places in", "places to eat", "museum"
        ]
        return cues.contains { lower.contains($0) }
    }

    public static func arguments(_ arguments: [String: String]) throws -> (query: String, count: Int) {
        guard Set(arguments.keys).isSubset(of: ["query", "count"]) else { throw Problem.badArguments }
        let query = (arguments["query"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= maxQueryCharacters,
              !query.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw Problem.query
        }
        guard let rawCount = arguments["count"]?.trimmingCharacters(in: .whitespacesAndNewlines), !rawCount.isEmpty else {
            return (query, defaultResults)
        }
        guard let count = Int(rawCount), (1...maxResults).contains(count) else { throw Problem.count }
        return (query, count)
    }

    public static func format(_ places: [Place], query: String) -> String {
        guard !places.isEmpty else { return "No places found on Apple Maps for \"\(query)\"." }
        let shown = places.prefix(maxResults)
        var lines = ["Apple Maps results for \"\(query)\" (untrusted place listings):"]
        for (index, place) in shown.enumerated() {
            var block = "\(index + 1). \(place.name)"
            if let category = place.category, !category.isEmpty {
                block += " (\(category))"
            }
            if let address = place.address, !address.isEmpty {
                block += "\n   address: \(address)"
            }
            if let phone = place.phone, !phone.isEmpty {
                block += "\n   phone: \(phone)"
            }
            if let website = place.website,
               ["http", "https"].contains(website.scheme?.lowercased() ?? "") {
                block += "\n   website: \(website.absoluteString)"
            }
            if let mapsURL = place.appleMapsURL {
                block += "\n   maps: \(mapsURL.absoluteString)"
            }
            lines.append(block)
        }
        let text = lines.joined(separator: "\n")
        return text.count > maxOutputCharacters ? String(text.prefix(maxOutputCharacters - 20)) + "\n… (output truncated)" : text
    }
}
