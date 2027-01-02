import Foundation

/// A curated offline city entry used by live world-clock and great-circle
/// distance cards. Zero network access; works before any model is downloaded.
public struct OfflineCity: Equatable, Sendable {
    public let name: String
    public let country: String
    public let latitude: Double
    public let longitude: Double
    public let timeZoneID: String
    public let aliases: [String]

    public init(
        name: String,
        country: String,
        latitude: Double,
        longitude: Double,
        timeZoneID: String,
        aliases: [String] = []
    ) {
        self.name = name
        self.country = country
        self.latitude = latitude
        self.longitude = longitude
        self.timeZoneID = timeZoneID
        self.aliases = aliases
    }
}

/// Offline world city catalog, great-circle distance helper, and compact
/// 72×36 (5°×5°) land mask for the dotted 3D globe.
public enum LiveVisualCities {
    public static let earthRadiusKilometers = 6371.0088

    public static let catalog: [OfflineCity] = [
        // Reference time zones
        OfflineCity(name: "UTC", country: "Universal", latitude: 51.4769, longitude: 0.0, timeZoneID: "UTC", aliases: ["gmt", "zulu", "coordinated universal time"]),

        // Finland & Nordics
        OfflineCity(name: "Helsinki", country: "Finland", latitude: 60.1699, longitude: 24.9384, timeZoneID: "Europe/Helsinki", aliases: ["hki", "stadi"]),
        OfflineCity(name: "Turku", country: "Finland", latitude: 60.4518, longitude: 22.2666, timeZoneID: "Europe/Helsinki", aliases: ["abo"]),
        OfflineCity(name: "Tampere", country: "Finland", latitude: 61.4978, longitude: 23.7610, timeZoneID: "Europe/Helsinki", aliases: ["tammerfors"]),
        OfflineCity(name: "Oulu", country: "Finland", latitude: 65.0121, longitude: 25.4651, timeZoneID: "Europe/Helsinki", aliases: ["uleaborg"]),
        OfflineCity(name: "Espoo", country: "Finland", latitude: 60.2055, longitude: 24.6559, timeZoneID: "Europe/Helsinki", aliases: ["esbo"]),
        OfflineCity(name: "Vantaa", country: "Finland", latitude: 60.2934, longitude: 25.0378, timeZoneID: "Europe/Helsinki"),
        OfflineCity(name: "Rovaniemi", country: "Finland", latitude: 66.5039, longitude: 25.7294, timeZoneID: "Europe/Helsinki"),
        OfflineCity(name: "Jyväskylä", country: "Finland", latitude: 62.2426, longitude: 25.7473, timeZoneID: "Europe/Helsinki", aliases: ["jyvaskyla"]),
        OfflineCity(name: "Kuopio", country: "Finland", latitude: 62.8924, longitude: 27.6770, timeZoneID: "Europe/Helsinki"),
        OfflineCity(name: "Stockholm", country: "Sweden", latitude: 59.3293, longitude: 18.0686, timeZoneID: "Europe/Stockholm"),
        OfflineCity(name: "Gothenburg", country: "Sweden", latitude: 57.7089, longitude: 11.9746, timeZoneID: "Europe/Stockholm", aliases: ["goteborg"]),
        OfflineCity(name: "Malmö", country: "Sweden", latitude: 55.6050, longitude: 13.0038, timeZoneID: "Europe/Stockholm", aliases: ["malmo"]),
        OfflineCity(name: "Oslo", country: "Norway", latitude: 59.9139, longitude: 10.7522, timeZoneID: "Europe/Oslo"),
        OfflineCity(name: "Bergen", country: "Norway", latitude: 60.3913, longitude: 5.3221, timeZoneID: "Europe/Oslo"),
        OfflineCity(name: "Tromsø", country: "Norway", latitude: 69.6492, longitude: 18.9553, timeZoneID: "Europe/Oslo", aliases: ["tromso"]),
        OfflineCity(name: "Copenhagen", country: "Denmark", latitude: 55.6761, longitude: 12.5683, timeZoneID: "Europe/Copenhagen", aliases: ["cph", "kobenhavn"]),
        OfflineCity(name: "Reykjavik", country: "Iceland", latitude: 64.1466, longitude: -21.9426, timeZoneID: "Atlantic/Reykjavik"),
        OfflineCity(name: "Tallinn", country: "Estonia", latitude: 59.4370, longitude: 24.7536, timeZoneID: "Europe/Tallinn"),
        OfflineCity(name: "Riga", country: "Latvia", latitude: 56.9496, longitude: 24.1052, timeZoneID: "Europe/Riga"),
        OfflineCity(name: "Vilnius", country: "Lithuania", latitude: 54.6872, longitude: 25.2797, timeZoneID: "Europe/Vilnius"),

        // Europe
        OfflineCity(name: "London", country: "UK", latitude: 51.5072, longitude: -0.1276, timeZoneID: "Europe/London", aliases: ["ldn", "uk", "england", "britain"]),
        OfflineCity(name: "Manchester", country: "UK", latitude: 53.4808, longitude: -2.2426, timeZoneID: "Europe/London"),
        OfflineCity(name: "Edinburgh", country: "UK", latitude: 55.9533, longitude: -3.1883, timeZoneID: "Europe/London", aliases: ["scotland"]),
        OfflineCity(name: "Dublin", country: "Ireland", latitude: 53.3498, longitude: -6.2603, timeZoneID: "Europe/Dublin", aliases: ["ireland"]),
        OfflineCity(name: "Paris", country: "France", latitude: 48.8566, longitude: 2.3522, timeZoneID: "Europe/Paris", aliases: ["france"]),
        OfflineCity(name: "Lyon", country: "France", latitude: 45.7640, longitude: 4.8357, timeZoneID: "Europe/Paris"),
        OfflineCity(name: "Marseille", country: "France", latitude: 43.2965, longitude: 5.3698, timeZoneID: "Europe/Paris"),
        OfflineCity(name: "Nice", country: "France", latitude: 43.7102, longitude: 7.2620, timeZoneID: "Europe/Paris"),
        OfflineCity(name: "Brussels", country: "Belgium", latitude: 50.8503, longitude: 4.3517, timeZoneID: "Europe/Brussels"),
        OfflineCity(name: "Amsterdam", country: "Netherlands", latitude: 52.3676, longitude: 4.9041, timeZoneID: "Europe/Amsterdam", aliases: ["ams", "holland", "netherlands"]),
        OfflineCity(name: "Rotterdam", country: "Netherlands", latitude: 51.9244, longitude: 4.4777, timeZoneID: "Europe/Amsterdam"),
        OfflineCity(name: "Luxembourg", country: "Luxembourg", latitude: 49.6116, longitude: 6.1319, timeZoneID: "Europe/Luxembourg"),
        OfflineCity(name: "Berlin", country: "Germany", latitude: 52.5200, longitude: 13.4050, timeZoneID: "Europe/Berlin", aliases: ["germany"]),
        OfflineCity(name: "Munich", country: "Germany", latitude: 48.1351, longitude: 11.5820, timeZoneID: "Europe/Berlin", aliases: ["munchen"]),
        OfflineCity(name: "Hamburg", country: "Germany", latitude: 53.5511, longitude: 9.9937, timeZoneID: "Europe/Berlin"),
        OfflineCity(name: "Frankfurt", country: "Germany", latitude: 50.1109, longitude: 8.6821, timeZoneID: "Europe/Berlin"),
        OfflineCity(name: "Cologne", country: "Germany", latitude: 50.9375, longitude: 6.9603, timeZoneID: "Europe/Berlin", aliases: ["koln"]),
        OfflineCity(name: "Zurich", country: "Switzerland", latitude: 47.3769, longitude: 8.5417, timeZoneID: "Europe/Zurich", aliases: ["zuerich", "switzerland"]),
        OfflineCity(name: "Geneva", country: "Switzerland", latitude: 46.2044, longitude: 6.1432, timeZoneID: "Europe/Zurich"),
        OfflineCity(name: "Vienna", country: "Austria", latitude: 48.2082, longitude: 16.3738, timeZoneID: "Europe/Vienna", aliases: ["wien"]),
        OfflineCity(name: "Madrid", country: "Spain", latitude: 40.4168, longitude: -3.7038, timeZoneID: "Europe/Madrid", aliases: ["spain"]),
        OfflineCity(name: "Barcelona", country: "Spain", latitude: 41.3874, longitude: 2.1686, timeZoneID: "Europe/Madrid", aliases: ["bcn"]),
        OfflineCity(name: "Valencia", country: "Spain", latitude: 39.4699, longitude: -0.3763, timeZoneID: "Europe/Madrid"),
        OfflineCity(name: "Seville", country: "Spain", latitude: 37.3891, longitude: -5.9845, timeZoneID: "Europe/Madrid", aliases: ["sevilla"]),
        OfflineCity(name: "Lisbon", country: "Portugal", latitude: 38.7223, longitude: -9.1393, timeZoneID: "Europe/Lisbon", aliases: ["lisboa", "portugal"]),
        OfflineCity(name: "Porto", country: "Portugal", latitude: 41.1579, longitude: -8.6291, timeZoneID: "Europe/Lisbon"),
        OfflineCity(name: "Rome", country: "Italy", latitude: 41.9028, longitude: 12.4964, timeZoneID: "Europe/Rome", aliases: ["roma", "italy"]),
        OfflineCity(name: "Milan", country: "Italy", latitude: 45.4642, longitude: 9.1900, timeZoneID: "Europe/Rome", aliases: ["milano"]),
        OfflineCity(name: "Florence", country: "Italy", latitude: 43.7696, longitude: 11.2558, timeZoneID: "Europe/Rome", aliases: ["firenze"]),
        OfflineCity(name: "Venice", country: "Italy", latitude: 45.4408, longitude: 12.3155, timeZoneID: "Europe/Rome", aliases: ["venezia"]),
        OfflineCity(name: "Naples", country: "Italy", latitude: 40.8518, longitude: 14.2681, timeZoneID: "Europe/Rome", aliases: ["napoli"]),
        OfflineCity(name: "Prague", country: "Czechia", latitude: 50.0755, longitude: 14.4378, timeZoneID: "Europe/Prague", aliases: ["praha"]),
        OfflineCity(name: "Warsaw", country: "Poland", latitude: 52.2297, longitude: 21.0122, timeZoneID: "Europe/Warsaw", aliases: ["warszawa"]),
        OfflineCity(name: "Krakow", country: "Poland", latitude: 50.0647, longitude: 19.9450, timeZoneID: "Europe/Warsaw", aliases: ["krakow"]),
        OfflineCity(name: "Budapest", country: "Hungary", latitude: 47.4979, longitude: 19.0402, timeZoneID: "Europe/Budapest"),
        OfflineCity(name: "Bucharest", country: "Romania", latitude: 44.4268, longitude: 26.1025, timeZoneID: "Europe/Bucharest"),
        OfflineCity(name: "Sofia", country: "Bulgaria", latitude: 42.6977, longitude: 23.3219, timeZoneID: "Europe/Sofia"),
        OfflineCity(name: "Belgrade", country: "Serbia", latitude: 44.7866, longitude: 20.4489, timeZoneID: "Europe/Belgrade"),
        OfflineCity(name: "Zagreb", country: "Croatia", latitude: 45.8150, longitude: 15.9819, timeZoneID: "Europe/Zagreb"),
        OfflineCity(name: "Ljubljana", country: "Slovenia", latitude: 46.0569, longitude: 14.5058, timeZoneID: "Europe/Ljubljana"),
        OfflineCity(name: "Athens", country: "Greece", latitude: 37.9838, longitude: 23.7275, timeZoneID: "Europe/Athens", aliases: ["greece"]),
        OfflineCity(name: "Istanbul", country: "Turkey", latitude: 41.0082, longitude: 28.9784, timeZoneID: "Europe/Istanbul", aliases: ["turkey"]),
        OfflineCity(name: "Ankara", country: "Turkey", latitude: 39.9334, longitude: 32.8597, timeZoneID: "Europe/Istanbul"),
        OfflineCity(name: "Kyiv", country: "Ukraine", latitude: 50.4501, longitude: 30.5234, timeZoneID: "Europe/Kyiv", aliases: ["kiev"]),
        OfflineCity(name: "Moscow", country: "Russia", latitude: 55.7558, longitude: 37.6173, timeZoneID: "Europe/Moscow"),
        OfflineCity(name: "Saint Petersburg", country: "Russia", latitude: 59.9343, longitude: 30.3351, timeZoneID: "Europe/Moscow", aliases: ["st petersburg", "petersburg"]),
        OfflineCity(name: "Valletta", country: "Malta", latitude: 35.8989, longitude: 14.5146, timeZoneID: "Europe/Malta"),

        // North America
        OfflineCity(name: "New York", country: "USA", latitude: 40.7128, longitude: -74.0060, timeZoneID: "America/New_York", aliases: ["nyc", "new york city", "manhattan", "ny"]),
        OfflineCity(name: "Boston", country: "USA", latitude: 42.3601, longitude: -71.0589, timeZoneID: "America/New_York"),
        OfflineCity(name: "Washington, D.C.", country: "USA", latitude: 38.9072, longitude: -77.0369, timeZoneID: "America/New_York", aliases: ["dc", "washington dc", "washington"]),
        OfflineCity(name: "Philadelphia", country: "USA", latitude: 39.9526, longitude: -75.1652, timeZoneID: "America/New_York", aliases: ["philly"]),
        OfflineCity(name: "Atlanta", country: "USA", latitude: 33.7490, longitude: -84.3880, timeZoneID: "America/New_York"),
        OfflineCity(name: "Miami", country: "USA", latitude: 25.7617, longitude: -80.1918, timeZoneID: "America/New_York"),
        OfflineCity(name: "Detroit", country: "USA", latitude: 42.3314, longitude: -83.0458, timeZoneID: "America/Detroit"),
        OfflineCity(name: "Chicago", country: "USA", latitude: 41.8781, longitude: -87.6298, timeZoneID: "America/Chicago"),
        OfflineCity(name: "Minneapolis", country: "USA", latitude: 44.9778, longitude: -93.2650, timeZoneID: "America/Chicago"),
        OfflineCity(name: "Houston", country: "USA", latitude: 29.7604, longitude: -95.3698, timeZoneID: "America/Chicago"),
        OfflineCity(name: "Dallas", country: "USA", latitude: 32.7767, longitude: -96.7970, timeZoneID: "America/Chicago"),
        OfflineCity(name: "Austin", country: "USA", latitude: 30.2672, longitude: -97.7431, timeZoneID: "America/Chicago"),
        OfflineCity(name: "New Orleans", country: "USA", latitude: 29.9511, longitude: -90.0715, timeZoneID: "America/Chicago"),
        OfflineCity(name: "Nashville", country: "USA", latitude: 36.1627, longitude: -86.7816, timeZoneID: "America/Chicago"),
        OfflineCity(name: "Denver", country: "USA", latitude: 39.7392, longitude: -104.9903, timeZoneID: "America/Denver"),
        OfflineCity(name: "Salt Lake City", country: "USA", latitude: 40.7608, longitude: -111.8910, timeZoneID: "America/Denver"),
        OfflineCity(name: "Phoenix", country: "USA", latitude: 33.4484, longitude: -112.0740, timeZoneID: "America/Phoenix"),
        OfflineCity(name: "Las Vegas", country: "USA", latitude: 36.1699, longitude: -115.1398, timeZoneID: "America/Los_Angeles", aliases: ["vegas"]),
        OfflineCity(name: "Los Angeles", country: "USA", latitude: 34.0522, longitude: -118.2437, timeZoneID: "America/Los_Angeles", aliases: ["la", "los angelos"]),
        OfflineCity(name: "San Diego", country: "USA", latitude: 32.7157, longitude: -117.1611, timeZoneID: "America/Los_Angeles"),
        OfflineCity(name: "San Francisco", country: "USA", latitude: 37.7749, longitude: -122.4194, timeZoneID: "America/Los_Angeles", aliases: ["sf", "san fran"]),
        OfflineCity(name: "San Jose", country: "USA", latitude: 37.3382, longitude: -121.8863, timeZoneID: "America/Los_Angeles"),
        OfflineCity(name: "Portland", country: "USA", latitude: 45.5152, longitude: -122.6784, timeZoneID: "America/Los_Angeles"),
        OfflineCity(name: "Seattle", country: "USA", latitude: 47.6062, longitude: -122.3321, timeZoneID: "America/Los_Angeles"),
        OfflineCity(name: "Anchorage", country: "USA", latitude: 61.2181, longitude: -149.9003, timeZoneID: "America/Anchorage", aliases: ["alaska"]),
        OfflineCity(name: "Honolulu", country: "USA", latitude: 21.3069, longitude: -157.8583, timeZoneID: "Pacific/Honolulu", aliases: ["hawaii"]),
        OfflineCity(name: "Toronto", country: "Canada", latitude: 43.6532, longitude: -79.3832, timeZoneID: "America/Toronto"),
        OfflineCity(name: "Montreal", country: "Canada", latitude: 45.5017, longitude: -73.5673, timeZoneID: "America/Toronto"),
        OfflineCity(name: "Ottawa", country: "Canada", latitude: 45.4215, longitude: -75.6972, timeZoneID: "America/Toronto"),
        OfflineCity(name: "Vancouver", country: "Canada", latitude: 49.2827, longitude: -123.1207, timeZoneID: "America/Vancouver"),
        OfflineCity(name: "Calgary", country: "Canada", latitude: 51.0447, longitude: -114.0719, timeZoneID: "America/Edmonton"),
        OfflineCity(name: "Mexico City", country: "Mexico", latitude: 19.4326, longitude: -99.1332, timeZoneID: "America/Mexico_City", aliases: ["cdmx", "mexico"]),
        OfflineCity(name: "Cancun", country: "Mexico", latitude: 21.1619, longitude: -86.8515, timeZoneID: "America/Cancun"),
        OfflineCity(name: "Havana", country: "Cuba", latitude: 23.1136, longitude: -82.3666, timeZoneID: "America/Havana"),
        OfflineCity(name: "Panama City", country: "Panama", latitude: 8.9824, longitude: -79.5199, timeZoneID: "America/Panama"),

        // South America
        OfflineCity(name: "Bogota", country: "Colombia", latitude: 4.7110, longitude: -74.0721, timeZoneID: "America/Bogota"),
        OfflineCity(name: "Medellin", country: "Colombia", latitude: 6.2442, longitude: -75.5812, timeZoneID: "America/Bogota"),
        OfflineCity(name: "Lima", country: "Peru", latitude: -12.0464, longitude: -77.0428, timeZoneID: "America/Lima"),
        OfflineCity(name: "Quito", country: "Ecuador", latitude: -0.1807, longitude: -78.4678, timeZoneID: "America/Guayaquil"),
        OfflineCity(name: "Santiago", country: "Chile", latitude: -33.4489, longitude: -70.6693, timeZoneID: "America/Santiago"),
        OfflineCity(name: "Buenos Aires", country: "Argentina", latitude: -34.6037, longitude: -58.3816, timeZoneID: "America/Argentina/Buenos_Aires", aliases: ["ba"]),
        OfflineCity(name: "Montevideo", country: "Uruguay", latitude: -34.9011, longitude: -56.1645, timeZoneID: "America/Montevideo"),
        OfflineCity(name: "São Paulo", country: "Brazil", latitude: -23.5505, longitude: -46.6333, timeZoneID: "America/Sao_Paulo", aliases: ["sao paulo", "sp"]),
        OfflineCity(name: "Rio de Janeiro", country: "Brazil", latitude: -22.9068, longitude: -43.1729, timeZoneID: "America/Sao_Paulo", aliases: ["rio"]),
        OfflineCity(name: "Brasilia", country: "Brazil", latitude: -15.7975, longitude: -47.8919, timeZoneID: "America/Sao_Paulo"),
        OfflineCity(name: "Caracas", country: "Venezuela", latitude: 10.4806, longitude: -66.9036, timeZoneID: "America/Caracas"),

        // Middle East & Africa
        OfflineCity(name: "Dubai", country: "UAE", latitude: 25.2048, longitude: 55.2708, timeZoneID: "Asia/Dubai", aliases: ["dxb", "uae"]),
        OfflineCity(name: "Abu Dhabi", country: "UAE", latitude: 24.4539, longitude: 54.3773, timeZoneID: "Asia/Dubai"),
        OfflineCity(name: "Doha", country: "Qatar", latitude: 25.2854, longitude: 51.5310, timeZoneID: "Asia/Qatar"),
        OfflineCity(name: "Riyadh", country: "Saudi Arabia", latitude: 24.7136, longitude: 46.6753, timeZoneID: "Asia/Riyadh"),
        OfflineCity(name: "Tel Aviv", country: "Israel", latitude: 32.0853, longitude: 34.7818, timeZoneID: "Asia/Jerusalem"),
        OfflineCity(name: "Jerusalem", country: "Israel", latitude: 31.7683, longitude: 35.2137, timeZoneID: "Asia/Jerusalem"),
        OfflineCity(name: "Amman", country: "Jordan", latitude: 31.9454, longitude: 35.9284, timeZoneID: "Asia/Amman"),
        OfflineCity(name: "Beirut", country: "Lebanon", latitude: 33.8938, longitude: 35.5018, timeZoneID: "Asia/Beirut"),
        OfflineCity(name: "Tehran", country: "Iran", latitude: 35.6892, longitude: 51.3890, timeZoneID: "Asia/Tehran"),
        OfflineCity(name: "Muscat", country: "Oman", latitude: 23.5880, longitude: 58.3829, timeZoneID: "Asia/Muscat"),
        OfflineCity(name: "Cairo", country: "Egypt", latitude: 30.0444, longitude: 31.2357, timeZoneID: "Africa/Cairo", aliases: ["egypt"]),
        OfflineCity(name: "Casablanca", country: "Morocco", latitude: 33.5731, longitude: -7.5898, timeZoneID: "Africa/Casablanca"),
        OfflineCity(name: "Marrakech", country: "Morocco", latitude: 31.6295, longitude: -7.9811, timeZoneID: "Africa/Casablanca"),
        OfflineCity(name: "Tunis", country: "Tunisia", latitude: 36.8065, longitude: 10.1815, timeZoneID: "Africa/Tunis"),
        OfflineCity(name: "Algiers", country: "Algeria", latitude: 36.7538, longitude: 3.0588, timeZoneID: "Africa/Algiers"),
        OfflineCity(name: "Lagos", country: "Nigeria", latitude: 6.5244, longitude: 3.3792, timeZoneID: "Africa/Lagos"),
        OfflineCity(name: "Accra", country: "Ghana", latitude: 5.6037, longitude: -0.1870, timeZoneID: "Africa/Accra"),
        OfflineCity(name: "Dakar", country: "Senegal", latitude: 14.7167, longitude: -17.4677, timeZoneID: "Africa/Dakar"),
        OfflineCity(name: "Nairobi", country: "Kenya", latitude: -1.2921, longitude: 36.8219, timeZoneID: "Africa/Nairobi"),
        OfflineCity(name: "Addis Ababa", country: "Ethiopia", latitude: 9.0320, longitude: 38.7469, timeZoneID: "Africa/Addis_Ababa"),
        OfflineCity(name: "Dar es Salaam", country: "Tanzania", latitude: -6.7924, longitude: 39.2083, timeZoneID: "Africa/Dar_es_Salaam"),
        OfflineCity(name: "Johannesburg", country: "South Africa", latitude: -26.2041, longitude: 28.0473, timeZoneID: "Africa/Johannesburg", aliases: ["joburg"]),
        OfflineCity(name: "Cape Town", country: "South Africa", latitude: -33.9249, longitude: 18.4241, timeZoneID: "Africa/Johannesburg"),

        // Asia
        OfflineCity(name: "Tokyo", country: "Japan", latitude: 35.6762, longitude: 139.6503, timeZoneID: "Asia/Tokyo", aliases: ["japan", "tyo"]),
        OfflineCity(name: "Osaka", country: "Japan", latitude: 34.6937, longitude: 135.5023, timeZoneID: "Asia/Tokyo"),
        OfflineCity(name: "Kyoto", country: "Japan", latitude: 35.0116, longitude: 135.7681, timeZoneID: "Asia/Tokyo"),
        OfflineCity(name: "Sapporo", country: "Japan", latitude: 43.0618, longitude: 141.3545, timeZoneID: "Asia/Tokyo"),
        OfflineCity(name: "Fukuoka", country: "Japan", latitude: 33.5904, longitude: 130.4017, timeZoneID: "Asia/Tokyo"),
        OfflineCity(name: "Seoul", country: "South Korea", latitude: 37.5665, longitude: 126.9780, timeZoneID: "Asia/Seoul", aliases: ["korea", "south korea"]),
        OfflineCity(name: "Busan", country: "South Korea", latitude: 35.1796, longitude: 129.0756, timeZoneID: "Asia/Seoul"),
        OfflineCity(name: "Beijing", country: "China", latitude: 39.9042, longitude: 116.4074, timeZoneID: "Asia/Shanghai", aliases: ["peking"]),
        OfflineCity(name: "Shanghai", country: "China", latitude: 31.2304, longitude: 121.4737, timeZoneID: "Asia/Shanghai", aliases: ["china"]),
        OfflineCity(name: "Shenzhen", country: "China", latitude: 22.5431, longitude: 114.0579, timeZoneID: "Asia/Shanghai"),
        OfflineCity(name: "Guangzhou", country: "China", latitude: 23.1291, longitude: 113.2644, timeZoneID: "Asia/Shanghai"),
        OfflineCity(name: "Chengdu", country: "China", latitude: 30.5728, longitude: 104.0668, timeZoneID: "Asia/Shanghai"),
        OfflineCity(name: "Hong Kong", country: "Hong Kong", latitude: 22.3193, longitude: 114.1694, timeZoneID: "Asia/Hong_Kong", aliases: ["hk"]),
        OfflineCity(name: "Taipei", country: "Taiwan", latitude: 25.0330, longitude: 121.5654, timeZoneID: "Asia/Taipei", aliases: ["taiwan"]),
        OfflineCity(name: "Singapore", country: "Singapore", latitude: 1.3521, longitude: 103.8198, timeZoneID: "Asia/Singapore", aliases: ["sg"]),
        OfflineCity(name: "Kuala Lumpur", country: "Malaysia", latitude: 3.1390, longitude: 101.6869, timeZoneID: "Asia/Kuala_Lumpur", aliases: ["kl"]),
        OfflineCity(name: "Bangkok", country: "Thailand", latitude: 13.7563, longitude: 100.5018, timeZoneID: "Asia/Bangkok", aliases: ["bkk", "thailand"]),
        OfflineCity(name: "Chiang Mai", country: "Thailand", latitude: 18.7883, longitude: 98.9853, timeZoneID: "Asia/Bangkok"),
        OfflineCity(name: "Ho Chi Minh City", country: "Vietnam", latitude: 10.8231, longitude: 106.6297, timeZoneID: "Asia/Ho_Chi_Minh", aliases: ["ho chi minh", "saigon", "hcmc"]),
        OfflineCity(name: "Hanoi", country: "Vietnam", latitude: 21.0285, longitude: 105.8542, timeZoneID: "Asia/Bangkok"),
        OfflineCity(name: "Jakarta", country: "Indonesia", latitude: -6.2088, longitude: 106.8456, timeZoneID: "Asia/Jakarta"),
        OfflineCity(name: "Bali", country: "Indonesia", latitude: -8.3405, longitude: 115.0920, timeZoneID: "Asia/Makassar", aliases: ["denpasar"]),
        OfflineCity(name: "Manila", country: "Philippines", latitude: 14.5995, longitude: 120.9842, timeZoneID: "Asia/Manila"),
        OfflineCity(name: "Mumbai", country: "India", latitude: 19.0760, longitude: 72.8777, timeZoneID: "Asia/Kolkata", aliases: ["bombay"]),
        OfflineCity(name: "New Delhi", country: "India", latitude: 28.6139, longitude: 77.2090, timeZoneID: "Asia/Kolkata", aliases: ["delhi", "india"]),
        OfflineCity(name: "Bengaluru", country: "India", latitude: 12.9716, longitude: 77.5946, timeZoneID: "Asia/Kolkata", aliases: ["bangalore"]),
        OfflineCity(name: "Chennai", country: "India", latitude: 13.0827, longitude: 80.2707, timeZoneID: "Asia/Kolkata"),
        OfflineCity(name: "Kolkata", country: "India", latitude: 22.5726, longitude: 88.3639, timeZoneID: "Asia/Kolkata", aliases: ["calcutta"]),
        OfflineCity(name: "Hyderabad", country: "India", latitude: 17.3850, longitude: 78.4867, timeZoneID: "Asia/Kolkata"),
        OfflineCity(name: "Colombo", country: "Sri Lanka", latitude: 6.9271, longitude: 79.8612, timeZoneID: "Asia/Colombo"),
        OfflineCity(name: "Kathmandu", country: "Nepal", latitude: 27.7172, longitude: 85.3240, timeZoneID: "Asia/Kathmandu"),
        OfflineCity(name: "Dhaka", country: "Bangladesh", latitude: 23.8103, longitude: 90.4125, timeZoneID: "Asia/Dhaka"),
        OfflineCity(name: "Karachi", country: "Pakistan", latitude: 24.8607, longitude: 67.0011, timeZoneID: "Asia/Karachi"),
        OfflineCity(name: "Lahore", country: "Pakistan", latitude: 31.5204, longitude: 74.3587, timeZoneID: "Asia/Karachi"),
        OfflineCity(name: "Islamabad", country: "Pakistan", latitude: 33.6844, longitude: 73.0479, timeZoneID: "Asia/Karachi"),
        OfflineCity(name: "Almaty", country: "Kazakhstan", latitude: 43.2389, longitude: 76.8897, timeZoneID: "Asia/Almaty"),
        OfflineCity(name: "Tashkent", country: "Uzbekistan", latitude: 41.2995, longitude: 69.2401, timeZoneID: "Asia/Tashkent"),
        OfflineCity(name: "Tbilisi", country: "Georgia", latitude: 41.7151, longitude: 44.8271, timeZoneID: "Asia/Tbilisi"),
        OfflineCity(name: "Yerevan", country: "Armenia", latitude: 40.1872, longitude: 44.5152, timeZoneID: "Asia/Yerevan"),
        OfflineCity(name: "Baku", country: "Azerbaijan", latitude: 40.4093, longitude: 49.8671, timeZoneID: "Asia/Baku"),
        OfflineCity(name: "Ulaanbaatar", country: "Mongolia", latitude: 47.8864, longitude: 106.9057, timeZoneID: "Asia/Ulaanbaatar"),

        // Oceania
        OfflineCity(name: "Sydney", country: "Australia", latitude: -33.8688, longitude: 151.2093, timeZoneID: "Australia/Sydney", aliases: ["syd", "australia"]),
        OfflineCity(name: "Melbourne", country: "Australia", latitude: -37.8136, longitude: 144.9631, timeZoneID: "Australia/Melbourne"),
        OfflineCity(name: "Brisbane", country: "Australia", latitude: -27.4705, longitude: 153.0260, timeZoneID: "Australia/Brisbane"),
        OfflineCity(name: "Perth", country: "Australia", latitude: -31.9505, longitude: 115.8605, timeZoneID: "Australia/Perth"),
        OfflineCity(name: "Adelaide", country: "Australia", latitude: -34.9285, longitude: 138.6007, timeZoneID: "Australia/Adelaide"),
        OfflineCity(name: "Auckland", country: "New Zealand", latitude: -36.8485, longitude: 174.7633, timeZoneID: "Pacific/Auckland", aliases: ["nz", "new zealand"]),
        OfflineCity(name: "Wellington", country: "New Zealand", latitude: -41.2865, longitude: 174.7762, timeZoneID: "Pacific/Auckland"),
        OfflineCity(name: "Fiji", country: "Fiji", latitude: -18.1248, longitude: 178.4501, timeZoneID: "Pacific/Fiji", aliases: ["suva"]),
    ]

    private static let index: [String: OfflineCity] = {
        var table: [String: OfflineCity] = [:]
        for city in catalog {
            table[normalize(city.name)] = city
            for alias in city.aliases {
                let key = normalize(alias)
                if table[key] == nil {
                    table[key] = city
                }
            }
        }
        return table
    }()

    private static let timeZoneIndex: [String: (cityName: String, timeZoneID: String)] = {
        var table: [String: (cityName: String, timeZoneID: String)] = [:]
        for id in TimeZone.knownTimeZoneIdentifiers {
            guard let last = id.split(separator: "/").last else { continue }
            let pretty = last.replacingOccurrences(of: "_", with: " ")
            let key = normalize(pretty)
            if !key.isEmpty, table[key] == nil {
                table[key] = (pretty, id)
            }
        }
        return table
    }()

    public static func normalize(_ raw: String) -> String {
        let folded = raw
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        var out = ""
        out.reserveCapacity(folded.count)
        var lastWasSpace = true
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.append(Character(scalar))
                lastWasSpace = false
            } else if !lastWasSpace && (CharacterSet.whitespaces.contains(scalar) || scalar == "-" || scalar == "_" || scalar == ".") {
                out.append(" ")
                lastWasSpace = true
            }
        }
        while out.last == " " { out.removeLast() }
        return out
    }

    public static func lookup(_ raw: String) -> OfflineCity? {
        let key = normalize(raw)
        guard !key.isEmpty else { return nil }
        return index[key]
    }

    public static func lookupTimeZone(_ raw: String) -> (cityName: String, timeZoneID: String)? {
        if let city = lookup(raw) {
            return (city.name, city.timeZoneID)
        }
        let key = normalize(raw)
        guard !key.isEmpty else { return nil }
        if key == "gmt" || key == "utc" { return ("UTC", "UTC") }
        return timeZoneIndex[key]
    }

    public static func hasCityPrefix(_ raw: String, excluding excludedName: String? = nil) -> Bool {
        let key = normalize(raw)
        guard !key.isEmpty else { return false }
        let excludedKey = excludedName.map(normalize)
        for (cityKey, city) in index {
            if let excludedKey, normalize(city.name) == excludedKey { continue }
            if cityKey.hasPrefix(key) { return true }
        }
        return false
    }

    public static func hasTimeZonePrefix(_ raw: String) -> Bool {
        let key = normalize(raw)
        guard !key.isEmpty else { return false }
        if "utc".hasPrefix(key) || "gmt".hasPrefix(key) { return true }
        if index.keys.contains(where: { $0.hasPrefix(key) }) { return true }
        return timeZoneIndex.keys.contains(where: { $0.hasPrefix(key) })
    }

    public static func haversineKilometers(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let rLat1 = lat1 * .pi / 180.0
        let rLat2 = lat2 * .pi / 180.0
        let sinHalfLat = sin(dLat * 0.5)
        let sinHalfLon = sin(dLon * 0.5)
        let a = min(1.0, max(0.0, sinHalfLat * sinHalfLat + cos(rLat1) * cos(rLat2) * sinHalfLon * sinHalfLon))
        return 2.0 * earthRadiusKilometers * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))
    }

    /// 72×36 (5°×5°) world continent mask. Row 0 = +87.5° lat, row 35 = -87.5°.
    /// Column 0 = -177.5° lon, column 71 = +177.5° lon.
    private static let landMask: [String] = [
        "........................................................................",
        "...........................###..........................................",
        ".......................#########........................................",
        "........................########....................#############.......",
        "...###############.......#####.........################################.",
        "...##############.........##.........##################################.",
        "...##....#########...###..........##....#############################...",
        "...........##############.........##.###########################...#....",
        "...........#############...........#############################........",
        "...........###########............###.########################..#.......",
        "............#########.............##......##################.#.#........",
        "............########..............#####...#..###############............",
        "..............###..#..............############.#############............",
        "..............###..##............##########.####..#########.............",
        "................##...............##############...###..###..............",
        ".................................############......#....##..#...........",
        "....................#####.........############..........#...#...........",
        "....................######............#######..........##.##............",
        "....................#######...........######............#.#...##........",
        "....................#########.........######..............#....##.......",
        ".....................########.........######..................#.#.......",
        "......................######..........#####..#...............####.......",
        "......................######...........####..#.............#######......",
        "......................####.............####................########.....",
        ".....................#####.............###.................########.....",
        ".....................####.......................................##....##",
        ".....................##...............................................#.",
        ".....................##.................................................",
        ".....................##.................................................",
        "........................................................................",
        "........................................................................",
        "....................#####.............................#######...........",
        "########################################################################",
        "########################################################################",
        "########################################################################",
        "########################################################################",
    ]

    private static let landBytes: [[UInt8]] = landMask.map { Array($0.utf8) }

    public static func isLand(latitude: Double, longitude: Double) -> Bool {
        guard latitude.isFinite, longitude.isFinite else { return false }
        let clampedLat = max(-89.999, min(89.999, latitude))
        var wrappedLon = (longitude + 180.0).truncatingRemainder(dividingBy: 360.0)
        if wrappedLon < 0 { wrappedLon += 360.0 }
        let row = max(0, min(35, Int(floor((90.0 - clampedLat) / 5.0))))
        let col = max(0, min(71, Int(floor(wrappedLon / 5.0))))
        return landBytes[row][col] == 0x23 // '#'
    }
}
