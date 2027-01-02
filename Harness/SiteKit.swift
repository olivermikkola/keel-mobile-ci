import Foundation

/// A one-page site is a small dictionary of plain text. The first lines of
/// index.html keep it readable with read_file, even after reopening a task.
enum SiteKit {
    static let name = "build_site"
    static let path = "index.html"
    private static let sections = ["about", "services", "menu", "pricing", "schedule", "quote", "faq", "contact"]
    static let fields = ["brand", "hero", "intro", "theme", "accent"] + sections
    static let tool: String = {
        // LFM3 guessed "clean" and "#3498db" when the values were not written here,
        // and left every list out when nothing said what a list looks like.
        func about(_ field: String) -> String {
            let values = field == "theme" ? themes : field == "accent" ? accents : []
            guard values.isEmpty else { return "\"enum\":[" + values.map { "\"\($0)\"" }.joined(separator: ",") + "]" }
            return "\"description\":\"\(hints[field] ?? "")\""
        }
        let properties = fields.map { "\"\($0)\":{\"type\":\"string\",\(about($0))}" }.joined(separator: ",")
        return #"{"type":"function","function":{"name":"build_site","description":"Write index.html as a finished, designed page from plain text. A new page needs brand and hero; fill every section that fits. To change the page, send only the changed fields; - removes one.","parameters":{"type":"object","properties":{\#(properties)},"additionalProperties":false}}}"#
    }()

    static let themes = ["paper", "night", "studio"]
    static let accents = ["clay", "mint", "blue", "gold"]
    private static let hints = [
        "brand": "Name of the business, person or event", "hero": "Short headline", "intro": "One or two sentences",
        "about": "A short paragraph", "services": "One per line: Name | what it is", "menu": "One per line: Name | price",
        "pricing": "One per line: Name | price", "schedule": "One per line: Time | what happens",
        "quote": "Only words the user gave", "faq": "One per line: Question? | Answer",
        "contact": "Hours, place, email, phone"
    ]

    private static let marker = #"<script type="application/json" id="keel-site-v1">"#
    private static let inputLimit = 8192
    private static let rowLimit = 12

    static func render(_ changes: [String: String], existing: String?) throws -> String {
        guard !changes.isEmpty, changes.keys.allSatisfy(fields.contains),
              changes.values.reduce(0, { $0 + $1.utf8.count }) <= inputLimit else {
            throw DirectorToolError.invalidCall("Use only build_site fields, up to 8192 bytes.")
        }
        var values: [String: String] = [:]
        if let page = existing {
            // Never silently erase a hand-written page or edits made outside this tool.
            guard page.utf8.count <= ExactEdit.newFileLimit,
                  let start = page.range(of: marker)?.upperBound,
                  let end = page[start...].range(of: "</script>")?.lowerBound,
                  let saved = try? JSONDecoder().decode([String:String].self, from: Data(page[start..<end].utf8)),
                  isUntouched(page) else {
                throw DirectorToolError.invalidCall("Custom index.html. Read it and use propose_edit.")
            }
            values = saved
        }
        let before = values
        for key in fields {
            // LFM3 sometimes emits empty optional tags. They must not
            // erase a previous value. Only a literal dash removes a field.
            guard let text = changes[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
            guard !text.utf8.contains(0) else { throw DirectorToolError.invalidCall("Give \(key) as plain text.") }
            if text == "-" { values[key] = nil; continue }
            switch key {
            // A look the kit does not have is no reason to lose the page: keep the one it has.
            case "theme": values[key] = known(text, themes, themeWords) ?? values[key]
            case "accent": values[key] = known(text, accents, accentWords) ?? values[key]
            case "services", "menu", "pricing", "schedule", "faq":
                var rows = rows(text, in: key)
                if key == "faq" {
                    rows.removeAll { $0.detail.isEmpty }
                    guard !rows.isEmpty else { throw DirectorToolError.invalidCall("Write each faq line as Question? | Answer.") }
                }
                guard rows.count <= rowLimit else { throw DirectorToolError.invalidCall("Use up to 12 rows in \(key).") }
                // "Cinnamon buns | 4 €" changes that price wherever it stands, and keeps the other rows.
                if key == "pricing", let menu = values["menu"], repeats(rows, menu) {
                    values[key] = nil // the same prices, already on the menu
                } else if let (home, merged) = merge(rows, into: values, before: before, sentFor: key) {
                    values[home] = merged
                } else {
                    values[key] = write(rows)
                }
            default: values[key] = text
            }
        }
        // One of the two is enough to go on; a page with neither has nothing to say.
        guard let brand = values["brand"] ?? values["hero"], let hero = values["hero"] ?? values["brand"] else {
            throw DirectorToolError.invalidCall("Include brand and hero.")
        }
        values["brand"] = brand
        values["hero"] = hero
        let theme = values["theme"] ?? "studio"
        let accent = values["accent"] ?? (theme == "paper" ? "clay" : "mint")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(values)
        guard data.count <= inputLimit else {
            throw DirectorToolError.invalidCall("Shorten the site to 8192 bytes of content.")
        }
        let source = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "<", with: #"\u003c"#)
            .replacingOccurrences(of: ">", with: #"\u003e"#)
            .replacingOccurrences(of: "&", with: #"\u0026"#)
        let active = sections.filter { values[$0] != nil }
        func title(_ key: String) -> String {
            switch key {
            case "faq": return "FAQ"
            case "quote": return "In their words"
            default: return key.capitalized
            }
        }
        func link(_ key: String) -> String { "<a href=\"#\(key)\">\(title(key))</a>" }
        let nav = active.map(link).joined()
        let target = active.contains("contact") ? "contact" : active.first
        let action = target.map { "<div class=\"action\">\(link($0)) ↘</div>" } ?? ""
        var body = ""
        for key in active {
            guard let text = values[key] else { continue }
            body += "<section id=\"\(key)\"><h2>\(title(key))</h2>"
            switch key {
            case "services", "pricing", "menu", "schedule", "faq":
                body += "<div class=\"items\">"
                for row in rows(text, in: key) {
                    let title = escape(row.title), detail = escape(row.detail)
                    if key == "faq" {
                        body += "<details><summary>\(title)</summary><p>\(detail)</p></details>"
                    } else {
                        body += "<article><h3>\(title)</h3>" + (detail.isEmpty ? "" : "<p>\(detail)</p>") + "</article>"
                    }
                }
                body += "</div>"
            case "quote": body += "<blockquote>\(escape(text))</blockquote>"
            default: body += "<p>\(escape(text))</p>"
            }
            body += "</section>\n"
        }
        let page = """
        <!doctype html>
        <html dir="auto"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        \(marker)\(source)</script>
        <title>\(escape(brand))</title><style>\(css)</style></head>
        <body class="\(theme) \(accent)" id="top">
        <header><strong>\(escape(brand))</strong><nav>\(nav)</nav></header>
        <main><div class="hero"><div><h1>\(escape(hero))</h1>
        \(values["intro"].map { "<p>\(escape($0))</p>" } ?? "")
        \(action)</div><div class="art" aria-hidden="true"></div></div>
        \(body)</main>
        <footer><strong>\(escape(brand))</strong><a href="#top">Back to top ↑</a></footer>
        </body></html>

        """
        let sealed = seal(page)
        guard sealed.utf8.count <= ExactEdit.newFileLimit else { throw EditPlanError.newFileSize }
        return sealed
    }

    /// The page ends with a checksum of itself. Comparing with what the kit draws today
    /// would turn every saved site into a "custom" page the day its design changes.
    private static let sealStart = "<!-- keel-site "

    private static func seal(_ page: String) -> String { page + sealStart + GitBlob.sha(page) + " -->\n" }

    private static func isUntouched(_ page: String) -> Bool {
        guard let at = page.range(of: sealStart, options: .backwards) else { return false }
        return seal(String(page[..<at.lowerBound])).utf8.elementsEqual(page.utf8)
    }

    // MARK: - Forgiving input

    struct Row: Equatable { var title: String; var detail: String }

    /// One row per line. Models also write "Rye bread: 5 €", "Rye bread - 5 €", list
    /// dashes and "Q: … / A: …" on two lines; each says the same thing.
    static func rows(_ text: String, in section: String) -> [Row] {
        var rows: [Row] = []
        for line in text.split(whereSeparator: \.isNewline) {
            var line = line.trimmingCharacters(in: .whitespaces)
            for bullet in ["- ", "* ", "• "] where line.hasPrefix(bullet) { line = String(line.dropFirst(bullet.count)) }
            if section == "faq" {
                for label in ["Q: ", "Question: "] where line.hasPrefix(label) { line = String(line.dropFirst(label.count)) }
                line = line.replacingOccurrences(of: "| Answer: ", with: "| ")
                if line.hasPrefix("A: "), let last = rows.last, last.detail.isEmpty {
                    rows[rows.count - 1].detail = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                    continue
                }
            }
            var parts = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if parts.count == 1 {
                let whole = parts[0]
                if section == "faq" {
                    if let mark = whole.firstIndex(of: "?") {
                        parts = [String(whole[...mark]), String(whole[whole.index(after: mark)...])]
                    }
                } else if section == "schedule", let time = whole.range(of: #"^(\d{1,2}[:.]\d{2}( ?[ap]m)?( ?[–-] ?\d{1,2}([:.]\d{2})?( ?[ap]m)?)?|\d{1,2} ?[–-] ?\d{1,2}( ?[ap]m)?|\d{1,2} ?[ap]m)(?=[\s:–—-])"#, options: [.regularExpression, .caseInsensitive]) {
                    parts = [String(whole[time]), whole[time.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " :–—-"))]
                } else if let cut = [": ", " – ", " — ", " - "].compactMap({ whole.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
                    parts = [String(whole[..<cut.lowerBound]), String(whole[cut.upperBound...])]
                }
                parts = parts.map { $0.trimmingCharacters(in: .whitespaces) }
            }
            guard let title = parts.first, !title.isEmpty else { continue }
            rows.append(Row(title: title, detail: parts.dropFirst().filter { !$0.isEmpty }.joined(separator: " · ")))
        }
        return rows
    }

    private static func write(_ rows: [Row]) -> String? {
        rows.isEmpty ? nil : rows.map { $0.detail.isEmpty ? $0.title : "\($0.title) | \($0.detail)" }.joined(separator: "\n")
    }

    /// Rows that only change details of rows already on the page, put in their place:
    /// a small model sends the one new price, not the list. Rows sent with nothing
    /// new are the list as it should be, so a row left out of them is removed.
    private static func merge(_ sent: [Row], into values: [String: String], before: [String: String], sentFor key: String) -> (String, String)? {
        // Prices stand in either of two lists; a new price finds its row in both.
        let homes = before[key] == nil && ["menu", "pricing"].contains(key) ? ["menu", "pricing"] : [key]
        for home in homes where before[home] != nil {
            guard let text = values[home] else { continue }
            var rows = rows(text, in: home)
            guard !sent.isEmpty, sent.count < rows.count || home != key else { continue }
            var changed = false
            var allFound = true
            for row in sent {
                guard let index = rows.firstIndex(where: { sameTitle($0.title, row.title) }) else { allFound = false; break }
                if !row.detail.isEmpty, rows[index].detail != row.detail { rows[index].detail = row.detail; changed = true }
            }
            if allFound, changed, let merged = write(rows) { return (home, merged) }
        }
        return nil
    }

    private static func repeats(_ sent: [Row], _ menu: String) -> Bool {
        let menu = rows(menu, in: "menu")
        return !sent.isEmpty && sent.allSatisfy { row in menu.contains { sameTitle($0.title, row.title) && $0.detail == row.detail } }
    }

    /// "Cinnamon Buns" and "cinnamon bun" are one product.
    private static func sameTitle(_ a: String, _ b: String) -> Bool {
        let a = a.lowercased().filter { $0.isLetter || $0.isNumber }, b = b.lowercased().filter { $0.isLetter || $0.isNumber }
        return !a.isEmpty && (a == b || a + "s" == b || b + "s" == a)
    }

    private static let themeWords = ["night": ["dark", "black", "midnight"], "paper": ["warm", "cream", "classic", "vintage", "rustic"],
                                     "studio": ["light", "white", "clean", "modern", "minimal"]]
    private static let accentWords = ["clay": ["red", "orange", "coral", "terracotta", "pink", "brown"], "gold": ["yellow", "amber"],
                                      "mint": ["green", "teal"], "blue": ["navy", "purple"]]

    private static func known(_ text: String, _ names: [String], _ words: [String: [String]]) -> String? {
        let asked = Set(text.lowercased().split { !$0.isLetter }.map(String.init))
        return names.first(where: asked.contains) ?? names.first { !asked.isDisjoint(with: words[$0] ?? []) }
    }

    // MARK: - When it is the wrong tool

    /// Things a page of text cannot do. LFM3 answered "a tip calculator" with a
    /// handsome page that calculates nothing, so the choice is made here.
    private static let working = #"\b(calculator|calculators|laskuri|converter|quiz|visa|stopwatch|timer|countdown|to-?do list|shopping cart|cart|ostoskori|checkout|log ?in|sign-?up|form|forms|lomake|search (?:field|box|bar)|filter buttons?|interactive|localstorage|peli|game(?! (?:night|store|shop|club|day)))\b"#

    static let builtFromFields = "This page is built from fields."

    /// Bonsai edited the finished HTML by hand: 177 seconds for one price, or only the
    /// hidden data, so the page still showed the old one. Told once a turn; a change
    /// the kit cannot make then goes through.
    static func checkHandEdit(_ call: DirectorCall, told: Bool, workspace: TaskWorkspace) throws {
        guard !told, call.name == "propose_edit" || call.name == "stage_file_edit", call.arguments["path"] == path,
              let page = try? workspace.read(path).text, isUntouched(page) else { return }
        throw DirectorToolError.invalidCall("\(builtFromFields) Call build_site with only the fields that change, for example menu with the line \"Cinnamon bun | 4 €\", or theme night for a dark look. Use propose_edit only for something no field can change.")
    }

    private static func workingWord(in request: String) -> Range<String.Index>? {
        request.range(of: working, options: [.regularExpression, .caseInsensitive])
    }

    /// What the grammar asks of this step. LFM3 skips every list, and when told what
    /// was missing it sent the same call again; a field it must write, it writes.
    static func shape(_ options: ToolCallGrammar.Options, request: String, workspace: TaskWorkspace) -> ToolCallGrammar.Options {
        var options = options
        let page = try? workspace.read(path).text
        if let page, !isUntouched(page) {
            options.withheld.insert(name)
        } else if workingWord(in: request) != nil {
            options.withheld.insert(name)
        } else if page == nil {
            options.demanded[name] = Set(["brand", "hero"] + missing(from: [:], request: request).map(\.section))
        }
        return options
    }

    /// The call as it should run. Refuses it when the user's message asks for a page
    /// that does things, and takes out what the model made up: `said` is everything
    /// the user and their files have told this chat. A new page without what the user
    /// asked for is refused once, saying what to add; the next call always goes through,
    /// because LFM3 can answer the same thing for ever.
    static func prepare(_ arguments: [String: String], request: String, said: String, mayAskAgain: Bool, workspace: TaskWorkspace) throws -> [String: String] {
        let page = try? workspace.read(path).text
        // A page written by hand is left to `render`, which points at propose_edit.
        if let page, !page.contains(marker) { return arguments }
        if let word = workingWord(in: request) {
            throw DirectorToolError.invalidCall("Nothing was built. The user asked for something that works (\"\(request[word])\"), and build_site only shows text. Call create_file with path index.html and the whole page: HTML, CSS and JavaScript in one file.")
        }
        var kept = arguments
        for (key, value) in arguments {
            // LFM3 sent "Hours, place, email or phone" back as the contact text, over the real hours.
            if let hint = hints[key], value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix(hint.lowercased()) { kept[key] = nil; continue }
            // It gave a bakery info@birchbakery.fi, which someone else may own.
            kept[key] = removeInvented(value, known: said + "\n" + (page ?? ""))
        }
        // LFM3 gave a photographer a 2,500 dollar session. A price the user did not give
        // goes, unless they asked for an example; a list with nothing left goes too.
        // "aino@example.com" does not ask for one.
        if request.range(of: #"(?<![@.\w-])(fictional|imaginary|example|sample|demo|made-?up|invent|make up|placeholder|keksi)\b(?!\.\w)"#, options: [.regularExpression, .caseInsensitive]) == nil {
            func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
            if let quote = kept["quote"], quote != "-", !plain(said + (page ?? "")).contains(plain(quote)) { kept["quote"] = nil }
            let known = numbers(in: said + "\n" + (page ?? ""))
            for key in ["menu", "pricing", "services"] {
                guard let text = kept[key], text.range(of: price, options: [.regularExpression, .caseInsensitive]) != nil else { continue }
                let rows = rows(text, in: key).map { row -> Row in
                    guard let found = row.detail.range(of: price, options: [.regularExpression, .caseInsensitive]),
                          numbers(in: String(row.detail[found])).isDisjoint(with: known) else { return row }
                    return Row(title: row.title, detail: "")
                }
                let left = key == "pricing" ? rows.filter { !$0.detail.isEmpty } : rows
                kept[key] = write(left)
            }
        }
        if request.range(of: dark, options: [.regularExpression, .caseInsensitive]) != nil { kept["theme"] = "night" }
        guard !kept.isEmpty else { throw DirectorToolError.invalidCall("Write the real text for \(arguments.keys.sorted().joined(separator: ", ")).") }
        if page == nil, mayAskAgain {
            let missing = missing(from: kept, request: request)
            if !missing.isEmpty {
                throw DirectorToolError.invalidCall("\(unfinished) Send build_site again with everything you had, and add " + missing.map(\.ask).joined(separator: "; and ") + ".")
            }
        }
        return kept
    }

    private static let dark = #"\bdark(er)? (theme|mode|look|design|colou?rs?|background|style|page|site|website)\b|\b(look|make it|go|turn it) (\w+ )?dark(er)?\b|\btumma (teema|tausta|ulkoasu)"#
    private static let email = #"[\w.+-]+@[\w-]+(\.[\w-]+)+"#
    private static let phone = #"\+?\(?\d[\dXx ()-]{6,}[\dXx]"#

    private static func removeInvented(_ text: String, known: String) -> String {
        var text = text
        // "Mill Park, [neighbourhood name]"
        while let blank = text.range(of: #",?\s*\[[^\]\n]{2,40}\]"#, options: .regularExpression), !known.contains(text[blank]) { text.removeSubrange(blank) }
        func digits(_ value: String) -> String { value.filter(\.isNumber) }
        for (pattern, label) in [(email, #"(e-?mail|sähköposti)"#), (phone, #"(phone|tel|call|puh|puhelin)"#)] {
            var from = text.startIndex
            while let found = text.range(of: #"([,;|·]\s*)?(\b"# + label + #"\b[.:]?\s*)?"# + pattern, options: [.regularExpression, .caseInsensitive], range: from..<text.endIndex) {
                let value = text[found].range(of: pattern, options: .regularExpression).map { String(text[$0]) } ?? ""
                // A year range or opening hours is no phone number.
                let blank = value.lowercased().contains("x") // "+358 XX XX XX"
                let harmless = pattern == phone && digits(value).count < 9 && !value.hasPrefix("+") && !blank
                if harmless || known.localizedCaseInsensitiveContains(value) || (pattern == phone && !blank && digits(known).contains(digits(value))) {
                    from = found.upperBound
                } else {
                    let offset = text.distance(from: text.startIndex, to: found.lowerBound)
                    text.removeSubrange(found)
                    from = text.index(text.startIndex, offsetBy: offset)
                }
            }
        }
        // What stood around it: "Turku. . ." and "| |".
        return text.replacingOccurrences(of: #"([.,;|·])(\s*[.,;|·])+(?=\s|$)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"[\s,;|·]+$"#, with: "", options: .regularExpression)
    }

    // MARK: - What the model reads back

    private static let asked: [(section: String, words: String)] = [
        ("services", #"\bservices?\b|\bpalvelut\b"#), ("schedule", #"\bschedule\b|\bprogram(me)?\b|\btimetable\b|\bohjelma\b"#),
        ("faq", #"\bfaqs?\b|\bquestions\b|\bkysymykset\b|\bkysymyksiä\b"#)
    ]
    private static let price = #"([€$£]\s?\d+([.,]\d+)?)|(\d+([.,]\d+)?\s?([€$£]|eur\b|euros?\b|dollars?\b))"#
    static let unfinished = "Not built yet: the user asked for more."

    private static func numbers(in text: String) -> Set<String> {
        Set(text.split { !($0.isNumber || $0 == "." || $0 == ",") }
            .map { $0.trimmingCharacters(in: .punctuationCharacters).replacingOccurrences(of: ",", with: ".") }.filter { !$0.isEmpty })
    }

    /// The user's own prices, and sections they named, that a call leaves out:
    /// LFM3 built the bakery a page without its breads.
    private static func missing(from values: [String: String], request: String) -> [(section: String, ask: String)] {
        var missing: [(section: String, ask: String)] = []
        let written = numbers(in: values.values.joined(separator: "\n"))
        var from = request.startIndex
        var prices: [String] = []
        while let found = request.range(of: price, options: [.regularExpression, .caseInsensitive], range: from..<request.endIndex) {
            let words = String(request[found])
            if numbers(in: words).isDisjoint(with: written) { prices.append(words) }
            from = found.upperBound
        }
        if !prices.isEmpty { missing.append(("menu", "menu, one line for each thing with its price (\(hints["menu"] ?? "")), for \(prices.joined(separator: ", "))")) }
        for (section, words) in asked where (values[section] ?? "").isEmpty && request.range(of: words, options: [.regularExpression, .caseInsensitive]) != nil {
            missing.append((section, "\(section) (\(hints[section] ?? ""))"))
        }
        return missing
    }

    /// What the page now holds, so the model reports that and stops.
    static func receipt(for page: String) -> String {
        guard let start = page.range(of: marker)?.upperBound, let end = page[start...].range(of: "</script>")?.lowerBound,
              let values = try? JSONDecoder().decode([String: String].self, from: Data(page[start..<end].utf8)) else { return "" }
        let has = sections.filter { values[$0] != nil }
        return "\nThe page is complete and ready to preview. Its sections: " + (has.isEmpty ? "only the headline" : has.joined(separator: ", "))
            + ". Do not write index.html again. Tell the user in one or two sentences what is on it."
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static let css = """
    *{box-sizing:border-box}
    body{--bg:#f6f7fa;--ink:#111923;--card:white;--radius:22px;--face:inherit;
    margin:auto;max-width:1220px;padding:0 6%;font:17px/1.55 system-ui,sans-serif;
    overflow-wrap:anywhere;color:var(--ink);background:var(--bg)}
    .paper{--bg:#fbf5e8;--ink:#33231c;--card:#f3e8d4;--radius:3px;--face:Georgia,serif}
    .night{--bg:#101317;--ink:#f6f5eb;--card:#20252c;--radius:12px}
    .mint{--tone:#88ebc5}.clay{--tone:#ff986e}.gold{--tone:#ffda69}.blue{--tone:#9ecaff}
    header,footer,nav{display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:8px 22px}
    header,footer{padding:24px 0}strong{font-size:1.28rem;letter-spacing:-.04em}
    a,summary{color:inherit;cursor:pointer;font-weight:600;padding:10px 0;text-underline-offset:5px}
    nav a{text-decoration:none;font-size:.95rem}a:hover{text-decoration:underline}
    .hero{display:grid;grid-template-columns:1.2fr 1fr;align-items:center;gap:6%;padding:6vw 0 8vw}
    .hero>*{min-width:0}
    h1,h2,h3,p,blockquote{margin:0}
    h1,h2,blockquote{font-family:var(--face);letter-spacing:-.05em;line-height:1.03;text-wrap:balance}
    h1{font-size:clamp(2.6rem,6.6vw,5.7rem)}h2,blockquote{font-size:clamp(2rem,4vw,3.2rem)}
    .paper h1,.paper h2{font-weight:400}.night h1{letter-spacing:-.065em}
    p,blockquote{white-space:pre-line;max-width:58ch}
    .hero p,section>p{font-size:1.2rem}.hero p{margin-top:24px}
    .action{display:inline-flex;align-items:center;gap:16px;background:var(--tone);color:#14181e;
    padding:3px 22px;margin-top:28px;border-radius:32px;position:relative}
    .action a{text-decoration:none}.action a:after{content:"";position:absolute;inset:0}
    .art{aspect-ratio:1;border-radius:var(--radius);background:
    radial-gradient(circle at 75% 25%,var(--ink) 0 15%,transparent 15.3%),
    repeating-radial-gradient(circle at bottom left,var(--tone) 0 7%,var(--ink) 7.2% 10%)}
    .paper .art{border-radius:50% 50% 4px 4px;background:
    radial-gradient(circle at 58% 36%,#fff5cd 0 16%,transparent 16.3%),
    radial-gradient(ellipse at 10% 110%,#24463c 0 40%,transparent 40.3%),
    radial-gradient(ellipse at 100% 100%,#657e62 0 42%,transparent 42.3%),var(--tone)}
    .night .art{background:repeating-radial-gradient(ellipse at 60% 48%,var(--bg) 0 4%,transparent 4.3% 6%),
    conic-gradient(var(--tone),var(--bg),var(--tone),var(--bg),var(--tone));border-radius:50%}
    section,footer{border-top:1px solid currentColor}
    section{padding:clamp(36px,6vw,80px) 0}h2{margin-bottom:28px}
    .items{display:grid;gap:14px;grid-template-columns:repeat(auto-fit,minmax(min(100%,240px),1fr))}
    article,details{background:var(--card);border-radius:var(--radius);padding:24px}
    h3{margin-bottom:10px}.items>*{min-width:0}
    #menu .items,#schedule .items,#faq .items{grid-template-columns:100%}
    #menu article,#schedule article{display:flex;justify-content:space-between;gap:16px;flex-wrap:wrap}
    #menu h3,#schedule h3{margin:0}details{padding:6px 20px}details p{padding:8px 0 16px}
    #pricing article{border-top:6px solid var(--tone)}
    #quote{padding:6%;background:var(--tone);color:#14181e}
    #quote h2{font:600 1rem system-ui;letter-spacing:0}
    @media(max-width:720px){.hero{grid-template-columns:100%;gap:32px;padding:36px 0}
    .art{aspect-ratio:1.75}.night .art{border-radius:var(--radius)}nav{justify-content:flex-start;gap:0 18px}}
    @media print{.art,nav,.action,footer{display:none}.hero{display:block}article{break-inside:avoid}}
    """
}
