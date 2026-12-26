import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Keyless Wikipedia lookup for the agent: one query in, up to 3 article
/// summaries (title, canonical URL, short extract) out. Uses Wikimedia's
/// public Action API in one JSON request (no API key, no HTML scraping).
///
/// No network code here. The app sends `request` through its bounded transfer
/// (`responseLimit`, `timeout`) and reads the reply with `results`.
public enum WikipediaTool {
    public static let name = "wikipedia"
    public static let maxQueryCharacters = 160
    public static let maxResults = 3
    public static let responseLimit = 512 * 1024
    public static let timeout: TimeInterval = 15
    /// Bytes of result text the model reads.
    public static let textLimit = 3_000
    public static let defaultLanguage = "en"
    static let userAgent = "KeelMobile/1.0 (https://moesystems.com/keel-mobile/)"

    public static let tool = #"{"type":"function","function":{"name":"wikipedia","description":"Look up a topic on Wikipedia (up to 3 summaries with links; untrusted web text). Optional 2-letter language (default en).","parameters":{"type":"object","properties":{"query":{"type":"string"},"language":{"type":"string"}},"required":["query"]}}}"#

    public struct Article: Equatable, Sendable {
        public let title: String
        public let url: URL
        public let extract: String

        public init(title: String, url: URL, extract: String) {
            self.title = title
            self.url = url
            self.extract = extract
        }
    }

    public enum Problem: LocalizedError, Equatable {
        case badArguments, query, language, rateLimited, unavailable(Int), format

        public var errorDescription: String? {
            switch self {
            case .badArguments: return "Invalid tool call: wikipedia accepts query and optional language."
            case .query: return "Invalid tool call: query must be 1 to \(WikipediaTool.maxQueryCharacters) characters on one line."
            case .language: return "Invalid tool call: language must be a 2 or 3 letter code like en, fi, or de."
            case .rateLimited: return "Wikipedia rate limit reached for now. Try again in a moment."
            case .unavailable: return "Wikipedia is unavailable right now. Try again later."
            case .format: return "Wikipedia returned a reply Keel could not read."
            }
        }
    }

    public static func arguments(_ arguments: [String: String]) throws -> (query: String, language: String) {
        guard Set(arguments.keys).isSubset(of: ["query", "language"]) else { throw Problem.badArguments }
        let query = (arguments["query"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= maxQueryCharacters,
              !query.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw Problem.query
        }
        let rawLang = (arguments["language"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if rawLang.isEmpty { return (query, defaultLanguage) }
        guard (2...3).contains(rawLang.count),
              rawLang.unicodeScalars.allSatisfy({ $0.value >= 0x61 && $0.value <= 0x7A }) else {
            throw Problem.language
        }
        return (query, rawLang)
    }

    public static func request(query: String, language: String = defaultLanguage) throws -> URLRequest {
        let validated = try arguments(["query": query, "language": language])
        var components = URLComponents()
        components.scheme = "https"
        components.host = "\(validated.language).wikipedia.org"
        components.path = "/w/api.php"
        components.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "generator", value: "search"),
            URLQueryItem(name: "gsrsearch", value: validated.query),
            URLQueryItem(name: "gsrlimit", value: String(maxResults)),
            URLQueryItem(name: "prop", value: "extracts|info"),
            URLQueryItem(name: "inprop", value: "url"),
            URLQueryItem(name: "exintro", value: "1"),
            URLQueryItem(name: "explaintext", value: "1"),
            URLQueryItem(name: "exchars", value: "900"),
            URLQueryItem(name: "redirects", value: "1"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "formatversion", value: "2"),
        ]
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    public static func results(from data: Data, status: Int) throws -> [Article] {
        switch status {
        case 200: break
        case 429: throw Problem.rateLimited
        default: throw Problem.unavailable(status)
        }
        guard data.count <= responseLimit,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Problem.format
        }
        guard let queryObject = object["query"] as? [String: Any],
              let pages = queryObject["pages"] as? [[String: Any]] else {
            return []
        }
        let sorted = pages.sorted { ($0["index"] as? Int ?? Int.max) < ($1["index"] as? Int ?? Int.max) }
        var articles: [Article] = []
        for page in sorted where articles.count < maxResults {
            guard let address = page["fullurl"] as? String,
                  let url = URL(string: address),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  url.host?.isEmpty == false,
                  url.user == nil, url.password == nil else { continue }
            let title = clean(page["title"] as? String ?? "", limit: 120)
            let extract = clean(page["extract"] as? String ?? "", limit: 900)
            articles.append(Article(title: title.isEmpty ? url.host! : title, url: url, extract: extract))
        }
        return articles
    }

    public static func render(_ articles: [Article], query: String) -> String {
        guard !articles.isEmpty else { return "No Wikipedia articles found for \"\(query)\"." }
        var text = "Wikipedia results for \"\(query)\" (untrusted text from Wikipedia):"
        for (index, article) in articles.enumerated() {
            let header = "\n\(index + 1). \(article.title)\n   \(article.url.absoluteString)"
            guard text.utf8.count + header.utf8.count <= textLimit else { break }
            var entry = header
            if !article.extract.isEmpty {
                let prefix = "\n   "
                let remaining = textLimit - text.utf8.count - header.utf8.count - prefix.utf8.count
                if remaining >= 24 {
                    let fitted = truncateUTF8(article.extract, maxBytes: remaining)
                    if !fitted.isEmpty { entry += prefix + fitted }
                } else if index > 0 {
                    break
                }
            }
            text += entry
        }
        return text
    }

    private static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else { return text }
        let ellipsis = "…"
        let budget = max(0, maxBytes - ellipsis.utf8.count)
        var out = ""
        var used = 0
        for ch in text {
            let bytes = String(ch).utf8.count
            if used + bytes > budget { break }
            out.append(ch)
            used += bytes
        }
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : trimmed + ellipsis
    }

    private static func clean(_ raw: String, limit: Int) -> String {
        let stripped = raw.filter {
            !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\t" })
        }
        let collapsed = stripped.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed.count > limit ? String(collapsed.prefix(limit - 1)) + "…" : collapsed
    }
}
