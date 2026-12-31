import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum ReadURLError: Error { case url, response, tooLarge, contentType, encoding }

/// Harness-only network tool. The app must explicitly wire it before it can run.
struct ReadURL {
    static let byteLimit = 512 * 1024
    static let textLimit = 4_000
    static let timeout: TimeInterval = 15

    struct Result: Equatable {
        let text: String
        let truncated: Bool
    }

    static func validatedURL(_ value: String) throws -> URL {
        guard value.utf8.count <= 4096, let url = URL(string: value),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else {
            throw ReadURLError.url
        }
        return url
    }

    func execute(_ call: RepositoryCall,
                 configuration: URLSessionConfiguration = .ephemeral) async throws -> Result {
        guard call.name == "read_url", let value = call.url else { throw RepositoryAgentError.call }
        let url = try Self.validatedURL(value)
        let config = configuration.copy() as! URLSessionConfiguration
        config.timeoutIntervalForRequest = Self.timeout
        config.timeoutIntervalForResource = Self.timeout
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.timeout)
        request.setValue("text/html, text/plain", forHTTPHeaderField: "Accept")
        let (data, response) = try await ReadURLTransfer.fetch(request, configuration: config, limit: Self.byteLimit)
        try Task.checkCancellation()
        // Redirects are deliberately refused; the model can request the destination explicitly.
        guard (200..<300).contains(response.statusCode) else { throw ReadURLError.response }
        guard let mime = response.mimeType?.lowercased(), ["text/html", "text/plain"].contains(mime) else {
            throw ReadURLError.contentType
        }
        guard let source = String(data: data, encoding: .utf8) else { throw ReadURLError.encoding }
        return Self.convert(source, html: mime == "text/html")
    }

    /// Always-non-content elements stripped before readability extraction.
    private static let nonContentTags: Set<String> = [
        "script", "style", "head", "noscript", "template", "svg", "canvas", "iframe", "object", "embed"
    ]

    /// Navigation and page-chrome elements stripped when real page content remains.
    private static let chromeTags: Set<String> = [
        "nav", "header", "footer", "aside", "form", "menu", "select", "button", "dialog"
    ]

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "deg": "°", "middot": "·", "bull": "•", "ndash": "–", "mdash": "—", "hellip": "…",
        "rsquo": "'", "lsquo": "'", "rdquo": "\"", "ldquo": "\"", "sbquo": ",", "bdquo": "\"",
        "copy": "©", "reg": "®", "trade": "™", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢",
        "times": "×", "divide": "÷", "plusmn": "±", "minus": "−", "laquo": "«", "raquo": "»",
        "thinsp": " ", "ensp": " ", "emsp": " ", "shy": "", "zwj": "", "zwnj": "",
        "sect": "§", "para": "¶", "frac12": "½", "frac14": "¼", "frac34": "¾", "sup2": "²", "sup3": "³", "micro": "µ"
    ]

    /// A bounded, inert readability extraction, not a browser. No scripts, styles or subresources run.
    static func convert(_ source: String, html: Bool = true) -> Result {
        var text = source
        if html {
            // Pass 1: strip comments and non-content elements in linear time (handles nested and unclosed tags).
            let withoutCode = stripCommentsAndBlocks(source, tags: nonContentTags)

            // Pass 2: prefer primary content (<main> or <article>) when it holds substantive text,
            // otherwise strip page chrome (<nav>, <header>, <footer>, <aside>, <form>, etc.) with safe fallback.
            let candidateHTML = pickReadableHTML(from: withoutCode)
            text = decodeEntities(stripRemainingTags(candidateHTML))
        }
        text = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        var output = ""
        var bytes = 0
        for character in text {
            guard bytes + character.utf8.count <= textLimit else { return Result(text: output, truncated: true) }
            bytes += character.utf8.count
            output.append(character)
        }
        return Result(text: output, truncated: false)
    }

    /// Selects the highest-signal HTML slice: prefers `<main>` or `<article>` regions when they
    /// contain meaningful text, else strips chrome tags from the full document if content remains.
    private static func pickReadableHTML(from html: String) -> String {
        for container in ["main", "article"] {
            let extracted = extractBlocks(from: html, tag: container)
            guard !extracted.isEmpty else { continue }
            let withoutChrome = stripCommentsAndBlocks(extracted, tags: chromeTags)
            let strippedLen = nonWhitespaceCount(stripRemainingTags(withoutChrome))
            if strippedLen >= 160 {
                return withoutChrome
            }
            let rawLen = nonWhitespaceCount(stripRemainingTags(extracted))
            if rawLen >= 160 {
                return extracted
            }
        }

        let withoutChrome = stripCommentsAndBlocks(html, tags: chromeTags)
        let kept = nonWhitespaceCount(stripRemainingTags(withoutChrome))
        if kept >= 40 {
            return withoutChrome
        }
        let total = nonWhitespaceCount(stripRemainingTags(html))
        if total > 0 && kept * 5 >= total {
            return withoutChrome
        }
        return html
    }

    private static func nonWhitespaceCount(_ s: String) -> Int {
        var count = 0
        for ch in s where !ch.isWhitespace {
            count += 1
            if count >= 2_000 { break }
        }
        return count
    }

    /// Extracts inner HTML of all top-level `<tag ...>...</tag>` blocks in a single linear pass.
    private static func extractBlocks(from html: String, tag target: String) -> String {
        let bytes = Array(html.utf8)
        let n = bytes.count
        var i = 0
        var chunks: [String] = []

        while i < n {
            guard bytes[i] == 0x3C else { i += 1; continue } // '<'
            if let (name, isClosing, selfClosing, endIdx) = parseTag(bytes, from: i),
               !isClosing, !selfClosing, name == target {
                let contentStart = endIdx
                var depth = 1
                var j = endIdx
                var contentEnd = n
                while j < n {
                    if bytes[j] == 0x3C, let (innerName, innerClosing, innerSelf, innerEnd) = parseTag(bytes, from: j) {
                        if innerName == target {
                            if innerClosing {
                                depth -= 1
                                if depth == 0 {
                                    contentEnd = j
                                    j = innerEnd
                                    break
                                }
                            } else if !innerSelf {
                                depth += 1
                            }
                        }
                        j = innerEnd
                    } else {
                        j += 1
                    }
                }
                if contentEnd > contentStart {
                    chunks.append(String(decoding: bytes[contentStart..<contentEnd], as: UTF8.self))
                }
                i = j
            } else {
                i += 1
            }
        }
        return chunks.joined(separator: " ")
    }

    /// Strips `<!-- ... -->` comments and any `<tag>...</tag>` block whose lowercased name is in `tags`.
    /// Linear time on arbitrary/malformed HTML; unclosed matching tags run to EOF.
    private static func stripCommentsAndBlocks(_ html: String, tags: Set<String>) -> String {
        let bytes = Array(html.utf8)
        let n = bytes.count
        var out: [UInt8] = []
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            if bytes[i] == 0x3C { // '<'
                // HTML comment <!-- ... -->
                if i + 3 < n && bytes[i + 1] == 0x21 && bytes[i + 2] == 0x2D && bytes[i + 3] == 0x2D {
                    var j = i + 4
                    while j + 2 < n {
                        if bytes[j] == 0x2D && bytes[j + 1] == 0x2D && bytes[j + 2] == 0x3E {
                            j += 3
                            break
                        }
                        j += 1
                    }
                    if j + 2 >= n { j = n }
                    out.append(0x20)
                    i = j
                    continue
                }

                if let (name, isClosing, selfClosing, endIdx) = parseTag(bytes, from: i),
                   !isClosing, tags.contains(name) {
                    out.append(0x20)
                    if selfClosing {
                        i = endIdx
                        continue
                    }
                    // For raw-text elements (<script>, <style>) skip directly to the first matching </name>.
                    // For structural elements (<nav>, <header>, etc.) track nesting depth so inner tags don't close early.
                    let rawText = (name == "script" || name == "style")
                    var depth = 1
                    var j = endIdx
                    while j < n {
                        if bytes[j] == 0x3C, let (innerName, innerClosing, innerSelf, innerEnd) = parseTag(bytes, from: j) {
                            if innerName == name {
                                if innerClosing {
                                    depth -= 1
                                    if depth == 0 {
                                        j = innerEnd
                                        break
                                    }
                                } else if !rawText && !innerSelf {
                                    depth += 1
                                }
                            }
                            j = innerEnd
                        } else {
                            j += 1
                        }
                    }
                    i = j
                    continue
                }
            }
            out.append(bytes[i])
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Parses an ASCII HTML tag starting at `bytes[start] == '<'`.
    /// Returns `(lowercasedName, isClosing, isSelfClosing, indexAfterGT)` or `nil` if not a tag.
    /// For unclosed non-closing tags like `<script` at EOF, `indexAfterGT == bytes.count` so raw blocks still strip cleanly.
    private static func parseTag(_ bytes: [UInt8], from start: Int) -> (String, Bool, Bool, Int)? {
        let n = bytes.count
        var i = start + 1
        guard i < n else { return nil }
        var isClosing = false
        if bytes[i] == 0x2F { // '/'
            isClosing = true
            i += 1
        }
        let nameStart = i
        while i < n && isASCIIAlphaNum(bytes[i]) {
            i += 1
        }
        guard i > nameStart && isASCIIAlpha(bytes[nameStart]) else { return nil }
        // Tag name must end at whitespace, '>', '/', or EOF (for unclosed raw tags like `<script`).
        if i < n {
            let next = bytes[i]
            guard next == 0x3E || next == 0x2F || isASCIIWhitespace(next) else { return nil }
        }
        var lowerName = [UInt8]()
        lowerName.reserveCapacity(i - nameStart)
        for k in nameStart..<i {
            let b = bytes[k]
            lowerName.append((b >= 0x41 && b <= 0x5A) ? (b + 32) : b)
        }
        let name = String(decoding: lowerName, as: UTF8.self)

        // Advance to closing '>' (stopping if another '<' begins a new tag so malformed input stays linear).
        var j = i
        var prevNonSpace: UInt8 = 0
        while j < n {
            let b = bytes[j]
            if b == 0x3E { // '>'
                return (name, isClosing, !isClosing && prevNonSpace == 0x2F, j + 1)
            }
            if b == 0x3C { // '<' — malformed unclosed tag; handle only if raw non-content tag
                return nil
            }
            if !isASCIIWhitespace(b) { prevNonSpace = b }
            j += 1
        }
        // Unclosed tag reaching EOF (e.g. "hello<script>unfinished" or repeated "<script").
        return (name, isClosing, false, n)
    }

    /// Replaces complete `<...>` tags with spaces in linear time, leaving bare `<` comparisons (like `a < b`) intact.
    private static func stripRemainingTags(_ html: String) -> String {
        let bytes = Array(html.utf8)
        let n = bytes.count
        var out: [UInt8] = []
        out.reserveCapacity(n)
        var i = 0
        while i < n {
            if bytes[i] == 0x3C {
                var j = i + 1
                var foundGT = false
                while j < n {
                    if bytes[j] == 0x3E {
                        foundGT = true
                        break
                    }
                    if bytes[j] == 0x3C {
                        break
                    }
                    j += 1
                }
                if foundGT {
                    out.append(0x20)
                    i = j + 1
                    continue
                }
            }
            out.append(bytes[i])
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Single-pass HTML entity decoder for common named entities and numeric (`&#...;` / `&#x...;`) entities.
    private static func decodeEntities(_ text: String) -> String {
        let bytes = Array(text.utf8)
        let n = bytes.count
        var out: [UInt8] = []
        out.reserveCapacity(n)
        var i = 0
        while i < n {
            if bytes[i] == 0x26 { // '&'
                var j = i + 1
                let limit = min(n, i + 12)
                var semi = -1
                while j < limit {
                    if bytes[j] == 0x3B { semi = j; break } // ';'
                    if bytes[j] == 0x26 || isASCIIWhitespace(bytes[j]) { break }
                    j += 1
                }
                if semi > i + 1 {
                    let key = String(decoding: bytes[(i + 1)..<semi], as: UTF8.self)
                    var decoded: String? = namedEntities[key]
                    if decoded == nil, key.hasPrefix("#") {
                        let lower = key.lowercased()
                        let hex = lower.hasPrefix("#x")
                        let digits = hex ? String(lower.dropFirst(2)) : String(lower.dropFirst(1))
                        if !digits.isEmpty,
                           let number = UInt32(digits, radix: hex ? 16 : 10),
                           let scalar = UnicodeScalar(number), number >= 32 {
                            decoded = String(scalar)
                        }
                    }
                    if let decoded {
                        out.append(contentsOf: decoded.utf8)
                        i = semi + 1
                        continue
                    }
                }
            }
            out.append(bytes[i])
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    @inline(__always) private static func isASCIIAlpha(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
    }

    @inline(__always) private static func isASCIIAlphaNum(_ b: UInt8) -> Bool {
        isASCIIAlpha(b) || (b >= 0x30 && b <= 0x39)
    }

    @inline(__always) private static func isASCIIWhitespace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0C
    }
}
