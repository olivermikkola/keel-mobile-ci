import Foundation

/// Deterministic, offline, zero-LLM visual card parsed directly from a user's
/// draft or sent message. Powers both the live as-you-type preview above the
/// composer and the saved card stored inside `ChatMessage`.
public struct LiveVisualCard: Codable, Equatable, Sendable {
    public struct BillSplit: Codable, Equatable, Sendable {
        public let currencySymbol: String
        public let subtotal: Double
        public let people: Int
        public let tipPercent: Double
        public let perPerson: Double
        public let total: Double
        public let tipAmount: Double
        public let label: String?

        public init(
            currencySymbol: String,
            subtotal: Double,
            people: Int,
            tipPercent: Double,
            perPerson: Double,
            total: Double,
            tipAmount: Double,
            label: String? = nil
        ) {
            self.currencySymbol = currencySymbol
            self.subtotal = subtotal
            self.people = people
            self.tipPercent = tipPercent
            self.perPerson = perPerson
            self.total = total
            self.tipAmount = tipAmount
            self.label = label
        }
    }

    public struct MathResult: Codable, Equatable, Sendable {
        public let expression: String
        public let result: Double
        public let formattedResult: String

        public init(expression: String, result: Double, formattedResult: String) {
            self.expression = expression
            self.result = result
            self.formattedResult = formattedResult
        }
    }

    public struct UnitConversion: Codable, Equatable, Sendable {
        public let inputValue: Double
        public let fromLabel: String
        public let outputValue: Double
        public let toLabel: String
        public let formattedInput: String
        public let formattedOutput: String

        public init(
            inputValue: Double,
            fromLabel: String,
            outputValue: Double,
            toLabel: String,
            formattedInput: String,
            formattedOutput: String
        ) {
            self.inputValue = inputValue
            self.fromLabel = fromLabel
            self.outputValue = outputValue
            self.toLabel = toLabel
            self.formattedInput = formattedInput
            self.formattedOutput = formattedOutput
        }
    }

    public struct WorldClock: Codable, Equatable, Sendable {
        public let cityName: String?
        public let timeZoneID: String
        public let hour24: Int
        public let minute: Int
        public let second: Int
        public let formattedTime: String
        public let relativeDay: String
        public let utcOffsetLabel: String
        public let isNight: Bool
        public let isTwilight: Bool
        public let capturedAt: Date

        public init(
            cityName: String?,
            timeZoneID: String,
            hour24: Int,
            minute: Int,
            second: Int,
            formattedTime: String,
            relativeDay: String,
            utcOffsetLabel: String,
            isNight: Bool,
            isTwilight: Bool,
            capturedAt: Date
        ) {
            self.cityName = cityName
            self.timeZoneID = timeZoneID
            self.hour24 = hour24
            self.minute = minute
            self.second = second
            self.formattedTime = formattedTime
            self.relativeDay = relativeDay
            self.utcOffsetLabel = utcOffsetLabel
            self.isNight = isNight
            self.isTwilight = isTwilight
            self.capturedAt = capturedAt
        }
    }

    public struct CityDistance: Codable, Equatable, Sendable {
        public let fromName: String
        public let fromLatitude: Double
        public let fromLongitude: Double
        public let toName: String
        public let toLatitude: Double
        public let toLongitude: Double
        public let kilometers: Double
        public let miles: Double

        public init(
            fromName: String,
            fromLatitude: Double,
            fromLongitude: Double,
            toName: String,
            toLatitude: Double,
            toLongitude: Double,
            kilometers: Double,
            miles: Double
        ) {
            self.fromName = fromName
            self.fromLatitude = fromLatitude
            self.fromLongitude = fromLongitude
            self.toName = toName
            self.toLatitude = toLatitude
            self.toLongitude = toLongitude
            self.kilometers = kilometers
            self.miles = miles
        }
    }

    public struct FunctionPlot: Codable, Equatable, Sendable {
        public let expression: String
        public let is3D: Bool
        public let domainMin: Double
        public let domainMax: Double
        public let gridSize: Int
        /// Row-major for 3D (`gridSize * gridSize`), linear for 2D (`gridSize`).
        /// Non-finite points are stored as `nil` so `JSONEncoder` always succeeds.
        public let samples: [Double?]
        public let minValue: Double
        public let maxValue: Double
        /// Sample indices where the line/contour must break before connecting to the next sample.
        public let breaks: [Int]?

        public init(
            expression: String,
            is3D: Bool,
            domainMin: Double,
            domainMax: Double,
            gridSize: Int,
            samples: [Double?],
            minValue: Double,
            maxValue: Double,
            breaks: [Int]? = nil
        ) {
            self.expression = expression
            self.is3D = is3D
            self.domainMin = domainMin
            self.domainMax = domainMax
            self.gridSize = gridSize
            self.samples = samples
            self.minValue = minValue
            self.maxValue = maxValue
            self.breaks = breaks
        }
    }

    public struct ColorSwatch: Codable, Equatable, Sendable {
        public let name: String
        public let hex: String
        public let red: Double
        public let green: Double
        public let blue: Double
        public let hue: Double
        public let saturation: Double
        public let lightness: Double
        public let prefersDarkText: Bool
        /// `"sun"` for warm saturated tones, `"wave"` otherwise.
        public let motif: String

        public init(
            name: String,
            hex: String,
            red: Double,
            green: Double,
            blue: Double,
            hue: Double,
            saturation: Double,
            lightness: Double,
            prefersDarkText: Bool,
            motif: String
        ) {
            self.name = name
            self.hex = hex
            self.red = red
            self.green = green
            self.blue = blue
            self.hue = hue
            self.saturation = saturation
            self.lightness = lightness
            self.prefersDarkText = prefersDarkText
            self.motif = motif
        }
    }

    public enum Kind: Codable, Equatable, Sendable {
        case billSplit(BillSplit)
        case math(MathResult)
        case unitConversion(UnitConversion)
        case worldClock(WorldClock)
        case distance(CityDistance)
        case plot(FunctionPlot)
        case color(ColorSwatch)
    }

    public let kind: Kind
    public let answerText: String
    public let note: String
    public let headline: String
    public let subtitle: String
    public let detail: String?

    public init(
        kind: Kind,
        answerText: String,
        note: String,
        headline: String,
        subtitle: String,
        detail: String? = nil
    ) {
        self.kind = kind
        self.answerText = answerText
        self.note = note
        self.headline = headline
        self.subtitle = subtitle
        self.detail = detail
    }

    /// Checks that a decoded card holds valid, finite data before rendering.
    public var isRenderable: Bool {
        switch kind {
        case .billSplit(let s):
            return s.subtotal.isFinite && s.subtotal > 0
                && s.perPerson.isFinite && s.total.isFinite && s.tipAmount.isFinite
                && s.tipPercent.isFinite && (0...100).contains(s.tipPercent)
                && (1...100).contains(s.people)
        case .math(let m):
            return m.result.isFinite
        case .unitConversion(let u):
            return u.inputValue.isFinite && u.outputValue.isFinite
        case .worldClock(let c):
            return (0...23).contains(c.hour24) && (0...59).contains(c.minute) && (0...59).contains(c.second)
                && TimeZone(identifier: c.timeZoneID) != nil
        case .distance(let d):
            return d.fromLatitude.isFinite && d.fromLongitude.isFinite
                && d.toLatitude.isFinite && d.toLongitude.isFinite
                && (-90...90).contains(d.fromLatitude) && (-90...90).contains(d.toLatitude)
                && (-180...180).contains(d.fromLongitude) && (-180...180).contains(d.toLongitude)
                && d.kilometers.isFinite && d.miles.isFinite && d.kilometers >= 0
        case .plot(let p):
            let validGrid = p.is3D
                ? (p.gridSize >= 2 && p.gridSize <= 25 && p.samples.count == p.gridSize * p.gridSize)
                : (p.gridSize >= 2 && p.gridSize <= 200 && p.samples.count == p.gridSize)
            let validBreaks = p.breaks.map { list in
                list.count <= p.samples.count && list.allSatisfy { (0..<p.samples.count).contains($0) }
            } ?? true
            return validGrid
                && validBreaks
                && p.domainMin.isFinite && p.domainMax.isFinite && p.domainMax > p.domainMin
                && p.minValue.isFinite && p.maxValue.isFinite && p.maxValue > p.minValue
                && p.samples.allSatisfy { $0.map(\.isFinite) ?? true }
                && p.samples.contains(where: { $0?.isFinite == true })
        case .color(let c):
            return c.red.isFinite && c.green.isFinite && c.blue.isFinite
                && c.hue.isFinite && c.saturation.isFinite && c.lightness.isFinite
                && (0...1).contains(c.red) && (0...1).contains(c.green) && (0...1).contains(c.blue)
        }
    }

    /// Parses a whole draft message into a visual card, or returns `nil` for
    /// anything ambiguous, incomplete, oversized, or multi-clause.
    public static func parse(
        _ raw: String,
        now: Date = Date(),
        localTimeZone: TimeZone = .current
    ) -> LiveVisualCard? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 180 else { return nil }
        guard !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }) else {
            return nil
        }
        if let card = parseBillSplit(trimmed) { return card }
        if let card = parseUnitConversion(trimmed) { return card }
        if let card = parseMath(trimmed) { return card }
        if let card = parseWorldClock(trimmed, now: now, localTimeZone: localTimeZone) { return card }
        if let card = parseDistance(trimmed) { return card }
        if let card = parsePlot(trimmed) { return card }
        if let card = parseColor(trimmed) { return card }
        return nil
    }

    /// Live as-you-type preview parser. Keeps a card visible through recognized
    /// partial continuations (such as `"plot sin(x) * "` or `"what time is it in tok"`),
    /// while clearing immediately for unrelated prose. Never used on send.
    public static func preview(
        draft: String,
        previous: LiveVisualCard?,
        now: Date = Date(),
        localTimeZone: TimeZone = .current
    ) -> LiveVisualCard? {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 180 else { return nil }
        guard !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }) else {
            return nil
        }
        if let exact = parse(trimmed, now: now, localTimeZone: localTimeZone) {
            return exact
        }
        if let clock = previewWorldClock(trimmed, previous: previous, now: now, localTimeZone: localTimeZone) {
            return clock
        }
        if let bill = previewBillSplit(trimmed) {
            return bill
        }
        if let plot = previewPlot(trimmed, previous: previous) {
            return plot
        }
        if let swatch = previewColor(trimmed) {
            return swatch
        }
        if let distance = previewDistance(trimmed, previous: previous) {
            return distance
        }
        return nil
    }

    // MARK: - Helpers

    private static let posix = Locale(identifier: "en_US_POSIX")
    private static let euler = 2.718281828459045

    private static func regexGroups(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        return (1..<match.numberOfRanges).map { index in
            guard let range = Range(match.range(at: index), in: text) else { return "" }
            return String(text[range])
        }
    }

    private static func decimalString(_ value: Decimal, fractionDigits: Int, groupThousands: Bool) -> String {
        var input = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &input, fractionDigits, .plain)
        let doubleValue = NSDecimalNumber(decimal: rounded).doubleValue
        if doubleValue == 0 {
            return fractionDigits > 0 ? "0." + String(repeating: "0", count: fractionDigits) : "0"
        }
        let raw = String(format: "%.\(fractionDigits)f", locale: posix, abs(doubleValue))
        let sign = doubleValue < 0 ? "-" : ""
        guard groupThousands else { return sign + raw }
        let parts = raw.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let grouped = addThousandsCommas(String(parts[0]))
        if parts.count == 2 { return sign + grouped + "." + parts[1] }
        return sign + grouped
    }

    private static func addThousandsCommas(_ digits: String) -> String {
        guard digits.count > 3 else { return digits }
        var result = ""
        let count = digits.count
        for (idx, ch) in digits.enumerated() {
            if idx > 0 && (count - idx) % 3 == 0 {
                result.append(",")
            }
            result.append(ch)
        }
        return result
    }

    private static func formatGroupedDistance(_ value: Double) -> String {
        if value < 10.0 {
            return String(format: "%.1f", locale: posix, value)
        }
        let rounded = Int64(value.rounded())
        return addThousandsCommas(String(rounded))
    }

    private static func formatMoney(_ value: Decimal, symbol: String, omitWholeDecimals: Bool) -> String {
        let zeroDecimalCurrency = symbol == "¥"
        if zeroDecimalCurrency {
            return symbol + decimalString(value, fractionDigits: 0, groupThousands: true)
        }
        if omitWholeDecimals {
            var copy = value
            var rounded = Decimal()
            NSDecimalRound(&rounded, &copy, 0, .plain)
            if rounded == value {
                return symbol + decimalString(value, fractionDigits: 0, groupThousands: true)
            }
        }
        return symbol + decimalString(value, fractionDigits: 2, groupThousands: true)
    }

    private static func parseDecimalNumber(_ raw: String) -> Decimal? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let cleaned: String
        if regexGroups(#"^(\d+,\d{2})$"#, trimmed) != nil {
            cleaned = trimmed.replacingOccurrences(of: ",", with: ".")
        } else {
            cleaned = trimmed.replacingOccurrences(of: ",", with: "")
        }
        guard let value = Decimal(string: cleaned, locale: posix), !value.isNaN else { return nil }
        return value
    }

    private static func formatTipPercent(_ value: Decimal) -> String {
        var copy = value
        var r0 = Decimal()
        var r1 = Decimal()
        NSDecimalRound(&r0, &copy, 0, .plain)
        if r0 == value { return decimalString(value, fractionDigits: 0, groupThousands: false) }
        NSDecimalRound(&r1, &copy, 1, .plain)
        if r1 == value { return decimalString(value, fractionDigits: 1, groupThousands: false) }
        return decimalString(value, fractionDigits: 2, groupThousands: false)
    }

    private static func currencySymbol(from token: String) -> String? {
        switch token.lowercased() {
        case "$", "usd": return "$"
        case "€", "eur": return "€"
        case "£", "gbp": return "£"
        case "¥", "jpy": return "¥"
        default: return nil
        }
    }

    // MARK: - 1. Bill Split & Tip

    private static let allowedBillLabels: Set<String> = [
        "dinner", "lunch", "breakfast", "brunch", "bill", "check", "tab",
        "drinks", "coffee", "pizza", "food", "groceries", "uber", "taxi",
        "hotel", "rent", "tickets", "trip", "meal", "bar"
    ]

    private static func parseBillSplit(_ text: String) -> LiveVisualCard? {
        var amountRaw: String?
        var symbol: String?
        var label: String?
        var people = 1
        var tipPercent: Decimal = 0
        var sawPeople = false
        var sawTip = false

        // Pattern A: "20% tip on $184" (optionally "for 4 people" or "split 4 ways")
        if let groups = regexGroups(
            #"^(\d{1,3}(?:\.\d{1,2})?)\s*%\s*tip\s+(?:on|for)\s+(?:([\$€£¥])\s*)?(\d{1,7},\d{2}|\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)(?:\s*(usd|eur|gbp|jpy))?(?=$|\s|,|\/)(?:\s+([a-z]+))?(?:\s*,?\s*(?:split|between|for|among|\/)\s*(\d{1,3})(?:\s+(?:people|person|ways|friends|guests))?)?[.?]?$"#,
            text
        ) {
            let leadSym = currencySymbol(from: groups[1])
            let trailSym = currencySymbol(from: groups[3])
            if let leadSym, let trailSym, leadSym != trailSym { return nil }
            let sym = leadSym ?? trailSym
            guard let sym, let tip = parseDecimalNumber(groups[0]) else { return nil }
            symbol = sym
            amountRaw = groups[2]
            tipPercent = tip
            sawTip = true
            let maybeLabel = groups[4].lowercased()
            if !maybeLabel.isEmpty {
                guard allowedBillLabels.contains(maybeLabel) else { return nil }
                label = maybeLabel
            }
            if !groups[5].isEmpty {
                guard let count = Int(groups[5]) else { return nil }
                people = count
                sawPeople = true
            }
        } else {
            // Pattern B: leading amount with currency symbol or "split <amount> ..."
            var working = text
            let hasLeadingSplit = regexGroups(#"^split\s+(.*)$"#, working) != nil
            if let stripped = regexGroups(#"^split\s+(?:a\s+|the\s+)?(.*)$"#, working)?.first {
                working = stripped
            }
            guard let head = regexGroups(
                #"^(?:([\$€£¥])\s*)?(\d{1,7},\d{2}|\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)(?:\s*(usd|eur|gbp|jpy))?(?=$|\s|\/|,\s)(.*)$"#,
                working
            ) else {
                return nil
            }
            let leadSym = currencySymbol(from: head[0])
            let trailSym = currencySymbol(from: head[2])
            if let leadSym, let trailSym, leadSym != trailSym { return nil }
            let sym = leadSym ?? trailSym
            guard sym != nil || hasLeadingSplit else { return nil }
            symbol = sym ?? "$"
            amountRaw = head[1]
            let remainder = head[3].trimmingCharacters(in: CharacterSet(charactersIn: " .?"))

            if !remainder.isEmpty {
                // Tag explicit split prepositions so bare numbers after a comma never count as people.
                let segments = remainder
                    .replacingOccurrences(of: #"\s+with\s+"#, with: ", ", options: [.regularExpression, .caseInsensitive])
                    .replacingOccurrences(of: #"\s+and\s+"#, with: ", ", options: [.regularExpression, .caseInsensitive])
                    .replacingOccurrences(of: #"(?:^|\s)between\s+"#, with: ", __split__ ", options: [.regularExpression, .caseInsensitive])
                    .replacingOccurrences(of: #"(?:^|\s)among\s+"#, with: ", __split__ ", options: [.regularExpression, .caseInsensitive])
                    .replacingOccurrences(of: #"(?:^|\s)split\s+"#, with: ", __split__ ", options: [.regularExpression, .caseInsensitive])
                    .replacingOccurrences(of: #"(?:^|\s)by\s+"#, with: ", __split__ ", options: [.regularExpression, .caseInsensitive])
                    .replacingOccurrences(of: #"(?:^|\s)for\s+"#, with: ", __split__ ", options: [.regularExpression, .caseInsensitive])
                    .replacingOccurrences(of: #"\s*/\s*"#, with: ", __split__ ", options: .regularExpression)
                    .split(separator: ",", omittingEmptySubsequences: true)
                    .map { $0.trimmingCharacters(in: .whitespaces) }

                var pendingLabel = true
                for (index, segment) in segments.enumerated() {
                    if segment.isEmpty { continue }
                    let tokens = segment.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                    var piece = segment
                    if index == 0, pendingLabel, let firstWord = tokens.first?.lowercased(),
                       allowedBillLabels.contains(firstWord) {
                        label = firstWord
                        pendingLabel = false
                        let rest = tokens.dropFirst().joined(separator: " ")
                        if rest.isEmpty { continue }
                        piece = rest
                    }
                    if let tipMatch = regexGroups(
                        #"^(?:(?:plus|\+)\s*)?(\d{1,3}(?:\.\d{1,2})?)\s*%(?:\s*tip)?$"#,
                        piece
                    ), let parsedTip = parseDecimalNumber(tipMatch[0]), !sawTip {
                        tipPercent = parsedTip
                        sawTip = true
                        continue
                    }
                    if let tipMatch = regexGroups(
                        #"^tip\s+(\d{1,3}(?:\.\d{1,2})?)\s*%?$"#,
                        piece
                    ), let parsedTip = parseDecimalNumber(tipMatch[0]), !sawTip {
                        tipPercent = parsedTip
                        sawTip = true
                        continue
                    }
                    if let peopleMatch = regexGroups(
                        #"^(?:__split__\s+)?(\d{1,3})(?:\s*(?:people|person|ways|friends|guests|ppl|pax))$"#,
                        piece
                    ), let parsedPeople = Int(peopleMatch[0]), !sawPeople {
                        people = parsedPeople
                        sawPeople = true
                        continue
                    }
                    if let barePeople = regexGroups(#"^__split__\s+(\d{1,3})$"#, piece),
                       let parsedPeople = Int(barePeople[0]), !sawPeople {
                        people = parsedPeople
                        sawPeople = true
                        continue
                    }
                    return nil
                }
                if hasLeadingSplit && !sawPeople {
                    return nil
                }
            } else if hasLeadingSplit {
                return nil
            }
        }

        guard let symbol,
              let amountRaw,
              let subtotal = parseDecimalNumber(amountRaw),
              subtotal > 0,
              subtotal <= 1_000_000,
              (1...100).contains(people),
              tipPercent >= 0,
              tipPercent <= 100 else {
            return nil
        }

        let scale = symbol == "¥" ? 0 : 2
        let minorFactor: Decimal = symbol == "¥" ? 1 : 100
        let tipAmountRaw = subtotal * tipPercent / Decimal(100)
        var tipAmount = tipAmountRaw
        var total = subtotal + tipAmountRaw
        var roundedTip = Decimal()
        var roundedTotal = Decimal()
        NSDecimalRound(&roundedTip, &tipAmount, scale, .plain)
        NSDecimalRound(&roundedTotal, &total, scale, .plain)

        let totalMinor = NSDecimalNumber(decimal: roundedTotal * minorFactor).int64Value
        let baseMinor = totalMinor / Int64(people)
        let remainderCount = Int(totalMinor % Int64(people))
        let baseCount = people - remainderCount
        let lowAmount = Decimal(baseMinor) / minorFactor
        let highAmount = Decimal(baseMinor + 1) / minorFactor

        let omitWhole = people == 1 && tipPercent == 0
        let lowMoney = formatMoney(lowAmount, symbol: symbol, omitWholeDecimals: omitWhole)
        let highMoney = formatMoney(highAmount, symbol: symbol, omitWholeDecimals: false)
        let tipText = formatTipPercent(tipPercent)
        let subtotalText = formatMoney(subtotal, symbol: symbol, omitWholeDecimals: true)
        let totalText = formatMoney(roundedTotal, symbol: symbol, omitWholeDecimals: false)
        let tipMoneyText = formatMoney(roundedTip, symbol: symbol, omitWholeDecimals: false)

        let headline: String
        let subtitle: String
        let detail: String?
        let answerText: String

        if people == 1 && tipPercent == 0 {
            headline = lowMoney
            subtitle = label ?? "total"
            detail = nil
            answerText = "\(headline) \(subtitle)"
        } else if people == 1 && tipPercent > 0 {
            headline = lowMoney
            subtitle = "with \(tipText)% tip"
            detail = "\(subtotalText) + \(tipMoneyText) tip"
            answerText = "\(headline) total (\(subtotalText) + \(tipMoneyText) for a \(tipText)% tip)."
        } else if remainderCount == 0 {
            headline = lowMoney
            if tipPercent == 0 {
                subtitle = "each"
                detail = "\(subtotalText) split \(people) ways"
                answerText = "\(headline) each (\(subtotalText) split \(people) ways)."
            } else {
                subtitle = "each, with the tip"
                detail = "Total \(totalText) · \(tipText)% tip (\(tipMoneyText))"
                answerText = "\(headline) each (\(totalText) total with \(tipText)% tip, \(tipMoneyText))."
            }
        } else {
            let highVerb = remainderCount == 1 ? "pays" : "pay"
            let lowVerb = baseCount == 1 ? "pays" : "pay"
            headline = "\(lowMoney)–\(highMoney)"
            subtitle = "\(remainderCount) \(highVerb) \(highMoney), \(baseCount) \(lowVerb) \(lowMoney)"
            detail = tipPercent > 0
                ? "Total \(totalText) · \(tipText)% tip (\(tipMoneyText))"
                : "Total \(totalText) split \(people) ways"
            answerText = "\(remainderCount) \(highVerb) \(highMoney) and \(baseCount) \(lowVerb) \(lowMoney) (total \(totalText))."
        }

        let perPersonValue = NSDecimalNumber(decimal: lowAmount).doubleValue
        let model = BillSplit(
            currencySymbol: symbol,
            subtotal: NSDecimalNumber(decimal: subtotal).doubleValue,
            people: people,
            tipPercent: NSDecimalNumber(decimal: tipPercent).doubleValue,
            perPerson: perPersonValue,
            total: NSDecimalNumber(decimal: roundedTotal).doubleValue,
            tipAmount: NSDecimalNumber(decimal: roundedTip).doubleValue,
            label: label
        )
        return LiveVisualCard(
            kind: .billSplit(model),
            answerText: answerText,
            note: "Calculated on this device",
            headline: headline,
            subtitle: subtitle,
            detail: detail
        )
    }

    // MARK: - 2. Unit Conversion

    private static func parseUnitConversion(_ text: String) -> LiveVisualCard? {
        let valueStr: String
        let fromRaw: String
        let toRaw: String

        if let groups = regexGroups(
            #"^(?:convert\s+|what(?:\s+is|['’]s)\s+|how\s+much\s+is\s+)?([+-]?\d{1,9}(?:,\d{3})*(?:\.\d{1,6})?)\s*°?\s*([a-zA-Zµ²/ ]{1,20}?)\s+(?:to|in|into|as|=)\s+°?\s*([a-zA-Zµ²/ ]{1,20}?)\s*[?]?$"#,
            text
        ) {
            valueStr = groups[0]
            fromRaw = groups[1]
            toRaw = groups[2]
        } else if let groups = regexGroups(
            #"^how\s+many\s+([a-zA-Zµ²/ ]{1,20}?)\s+(?:are\s+)?in\s+([+-]?\d{1,9}(?:,\d{3})*(?:\.\d{1,6})?)\s*°?\s*([a-zA-Zµ²/ ]{1,20}?)\s*[?]?$"#,
            text
        ) {
            toRaw = groups[0]
            valueStr = groups[1]
            fromRaw = groups[2]
        } else {
            return nil
        }

        let cleaned = valueStr.replacingOccurrences(of: ",", with: "")
        guard let inputValue = Double(cleaned), inputValue.isFinite else { return nil }
        guard let (converted, fromLabel, toLabel) = try? CalculateTool.convert(inputValue, from: fromRaw, to: toRaw) else {
            return nil
        }
        guard fromLabel != toLabel else { return nil }

        let formattedInput = CalculateTool.formatNumber(inputValue)
        let formattedOutput = formatUnitNumber(converted)
        let headline = "\(formattedOutput) \(toLabel)"
        let subtitle = "\(formattedInput) \(fromLabel)"
        let answerText = "\(formattedInput) \(fromLabel) = \(formattedOutput) \(toLabel)"

        return LiveVisualCard(
            kind: .unitConversion(UnitConversion(
                inputValue: inputValue,
                fromLabel: fromLabel,
                outputValue: converted,
                toLabel: toLabel,
                formattedInput: formattedInput,
                formattedOutput: formattedOutput
            )),
            answerText: answerText,
            note: "Calculated on this device",
            headline: headline,
            subtitle: subtitle
        )
    }

    private static func formatUnitNumber(_ value: Double) -> String {
        if value == 0 { return "0" }
        let absVal = abs(value)
        if absVal >= 1e9 || absVal < 1e-6 {
            return CalculateTool.formatNumber(value)
        }
        if absVal < 1.0 {
            let digits = max(0, min(10, 3 - Int(floor(log10(absVal)))))
            var s = String(format: "%.\(digits)f", locale: posix, value)
            while s.contains(".") && (s.hasSuffix("0") || s.hasSuffix(".")) {
                s.removeLast()
            }
            return s == "-0" ? "0" : s
        }
        let roundedInt = value.rounded()
        if abs(value - roundedInt) < 1e-9 {
            return String(Int64(roundedInt))
        }
        let rounded = (value * 100.0).rounded() / 100.0
        var s = String(format: "%.2f", locale: posix, rounded)
        while s.contains(".") && (s.hasSuffix("0") || s.hasSuffix(".")) {
            s.removeLast()
        }
        return s
    }

    // MARK: - 3. Math / Quick Arithmetic

    private static func parseMath(_ text: String) -> LiveVisualCard? {
        guard !QuickArithmetic.isAmbiguousNonMath(text) else { return nil }
        let lowerWhole = text.lowercased()
        let hasExplicitMathCue = ["calculate ", "compute ", "what is ", "what's ", "what’s ", "how much is "]
            .contains(where: { lowerWhole.hasPrefix($0) })
            || text.contains("=")

        if let quick = QuickArithmetic.answer(text) {
            // Leave error responses (e.g. divide by zero) and exact 17-36 digit
            // integer products for plain QuickArithmetic so no digits truncate.
            guard !quick.hasPrefix("Cannot "), quick.count <= 16 else { return nil }
            let numeric = Double(quick.replacingOccurrences(of: "≈ ", with: "")) ?? 0
            return LiveVisualCard(
                kind: .math(MathResult(expression: text, result: numeric, formattedResult: quick)),
                answerText: quick,
                note: "Calculated on this device",
                headline: quick,
                subtitle: cleanMathSubtitle(text)
            )
        }

        // More complex expressions via CalculateTool (e.g., "15% of 240", "sqrt(144)", "(12+8)*3").
        let stripped = regexGroups(
            #"^(?:(?:what\s+is|what['’]s|how\s+much\s+is|calculate|compute)\s+)?(.+?)\s*[?!.=]?$"#,
            text
        )?.first?.trimmingCharacters(in: .whitespaces) ?? text
        // Never evaluate 16+ digit integer expressions through Double.
        guard regexGroups(#"(\d{16,})"#, stripped) == nil else { return nil }

        let lower = stripped.lowercased()
        // Never intercept plot prompts or variables.
        guard !lower.hasPrefix("plot "), !lower.hasPrefix("graph ") else { return nil }

        // Require clear math intent: a math function, a "% of" phrase, or a binary operator
        // after stripping any leading unary +/- (blocks "+358401234567", "-42", and "2 of 5").
        let afterLeadingSign = stripped.drop(while: { $0 == "+" || $0 == "-" || $0 == "−" || $0 == "–" || $0 == " " })
        let hasPercentOf = regexGroups(#"%\s+of\s+"#, lower) != nil
        let hasFunction = ["sqrt(", "sin(", "cos(", "tan(", "asin(", "acos(", "atan(",
                           "ln(", "log(", "log10(", "log2(", "abs(", "round(", "floor(", "ceil(",
                           "pow(", "exp(", "min(", "max("].contains(where: lower.contains)
        let hasBinaryOperator = afterLeadingSign.contains(where: { "+-*/^×÷−–".contains($0) })
            || regexGroups(#"(?:\d|\))\s*\("#, String(afterLeadingSign)) != nil
            || regexGroups(#"\d\s*(?:pi|π)\b"#, String(afterLeadingSign).lowercased()) != nil
        let hasTrailingPercent = afterLeadingSign.contains("%") && hasExplicitMathCue
        guard hasPercentOf || hasFunction || hasBinaryOperator || hasTrailingPercent else { return nil }
        if !hasPercentOf && regexGroups(#"\bof\b"#, lower) != nil { return nil }

        guard let result = try? CalculateTool.evaluate(stripped), result.isFinite else { return nil }
        let formatted = CalculateTool.formatNumber(result)
        return LiveVisualCard(
            kind: .math(MathResult(expression: stripped, result: result, formattedResult: formatted)),
            answerText: formatted,
            note: "Calculated on this device",
            headline: formatted,
            subtitle: stripped
        )
    }

    private static func cleanMathSubtitle(_ text: String) -> String {
        if let body = regexGroups(
            #"^(?:(?:what\s+is|what['’]s|how\s+much\s+is|calculate|compute)\s+)?(.+?)\s*[?!.=]?(?:\s+reply with (?:just |only )?the number[.!]?)?$"#,
            text
        )?.first?.trimmingCharacters(in: .whitespaces), !body.isEmpty {
            return body
        }
        return text
    }

    // MARK: - 4. World Clock

    private static func parseWorldClock(
        _ text: String,
        now: Date,
        localTimeZone: TimeZone
    ) -> LiveVisualCard? {
        if regexGroups(
            #"^(?:what\s+time\s+is(?:\s+it)?|what['’]s\s+the\s+time|current\s+time|time\s+now)\s*[?]?$"#,
            text
        ) != nil {
            let state = worldClockState(cityName: nil, timeZone: localTimeZone, now: now, localTimeZone: localTimeZone)
            return LiveVisualCard(
                kind: .worldClock(state),
                answerText: "\(state.formattedTime) where you are (\(state.utcOffsetLabel)).",
                note: "Clock on this device",
                headline: state.formattedTime,
                subtitle: "where you are",
                detail: state.utcOffsetLabel
            )
        }

        let rawCity: String
        if let match = regexGroups(
            #"^(?:what\s+time\s+(?:is\s+it\s+)?in|what['’]s\s+the\s+time\s+in|current\s+time\s+in|time\s+in)\s+([a-zA-ZÀ-ÿ ,.'’-]{2,40})\s*[?]?$"#,
            text
        )?.first {
            rawCity = match
        } else if let match = regexGroups(
            #"^([a-zA-ZÀ-ÿ ,.'’-]{2,32})\s+time\s*[?]?$"#,
            text
        )?.first {
            let normalized = LiveVisualCities.normalize(match)
            guard !["what", "current", "the", "my", "local", "good", "real", "full", "part", "one", "some", "any", "next", "last", "first", "all", "big"].contains(normalized) else {
                return nil
            }
            rawCity = match
        } else {
            return nil
        }

        guard let resolved = LiveVisualCities.lookupTimeZone(rawCity),
              let targetTZ = TimeZone(identifier: resolved.timeZoneID) else {
            return nil
        }
        let state = worldClockState(cityName: resolved.cityName, timeZone: targetTZ, now: now, localTimeZone: localTimeZone)
        let subtitle = "\(state.relativeDay), in \(resolved.cityName)"
        return LiveVisualCard(
            kind: .worldClock(state),
            answerText: "\(state.formattedTime) \(subtitle) (\(state.utcOffsetLabel)).",
            note: "Clock on this device",
            headline: state.formattedTime,
            subtitle: subtitle,
            detail: state.utcOffsetLabel
        )
    }

    /// Computes a live clock state for `now` in `timeZone` relative to `localTimeZone`.
    public static func worldClockState(
        cityName: String?,
        timeZone: TimeZone,
        now: Date,
        localTimeZone: TimeZone = .current
    ) -> WorldClock {
        var targetCal = Calendar(identifier: .gregorian)
        targetCal.timeZone = timeZone
        let tComps = targetCal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        let hour24 = tComps.hour ?? 0
        let minute = tComps.minute ?? 0
        let second = tComps.second ?? 0

        let period = hour24 >= 12 ? "PM" : "AM"
        let hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12
        let formattedTime = String(format: "%d:%02d %@", locale: posix, hour12, minute, period)

        var localCal = Calendar(identifier: .gregorian)
        localCal.timeZone = localTimeZone
        let lComps = localCal.dateComponents([.year, .month, .day], from: now)

        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let relativeDay: String
        if let localDay = utcCal.date(from: DateComponents(year: lComps.year, month: lComps.month, day: lComps.day)),
           let targetDay = utcCal.date(from: DateComponents(year: tComps.year, month: tComps.month, day: tComps.day)),
           let delta = utcCal.dateComponents([.day], from: localDay, to: targetDay).day {
            if delta == 1 { relativeDay = "tomorrow" }
            else if delta == -1 { relativeDay = "yesterday" }
            else if delta > 1 { relativeDay = "in \(delta) days" }
            else if delta < -1 { relativeDay = "\(-delta) days ago" }
            else { relativeDay = "today" }
        } else {
            relativeDay = "today"
        }

        let offsetSec = timeZone.secondsFromGMT(for: now)
        let offsetLabel: String
        if offsetSec == 0 {
            offsetLabel = "UTC"
        } else {
            let sign = offsetSec >= 0 ? "+" : "-"
            let absSec = abs(offsetSec)
            let hrs = absSec / 3600
            let mins = (absSec % 3600) / 60
            offsetLabel = mins == 0 ? "UTC\(sign)\(hrs)" : String(format: "UTC%@%d:%02d", locale: posix, sign, hrs, mins)
        }

        let isNight = hour24 < 6 || hour24 >= 20
        let isTwilight = hour24 == 6 || hour24 == 19

        return WorldClock(
            cityName: cityName,
            timeZoneID: timeZone.identifier,
            hour24: hour24,
            minute: minute,
            second: second,
            formattedTime: formattedTime,
            relativeDay: relativeDay,
            utcOffsetLabel: offsetLabel,
            isNight: isNight,
            isTwilight: isTwilight,
            capturedAt: now
        )
    }

    // MARK: - 5. City Distance

    private static func parseDistance(_ text: String) -> LiveVisualCard? {
        let patterns = [
            #"^how\s+far\s+(?:is\s+)?([a-zA-ZÀ-ÿ ,.'’-]{2,40}?)\s+from\s+([a-zA-ZÀ-ÿ ,.'’-]{2,40})\s*[?]?$"#,
            #"^how\s+far\s+from\s+([a-zA-ZÀ-ÿ ,.'’-]{2,40}?)\s+to\s+([a-zA-ZÀ-ÿ ,.'’-]{2,40})\s*[?]?$"#,
            #"^distance\s+from\s+([a-zA-ZÀ-ÿ ,.'’-]{2,40}?)\s+to\s+([a-zA-ZÀ-ÿ ,.'’-]{2,40})\s*[?]?$"#,
            #"^distance\s+between\s+([a-zA-ZÀ-ÿ ,.'’-]{2,40}?)\s+and\s+([a-zA-ZÀ-ÿ ,.'’-]{2,40})\s*[?]?$"#,
            #"^([a-zA-ZÀ-ÿ ,.'’-]{2,40}?)\s+to\s+([a-zA-ZÀ-ÿ ,.'’-]{2,40}?)\s+distance\s*[?]?$"#,
        ]
        var pair: (String, String)?
        for pattern in patterns {
            if let groups = regexGroups(pattern, text), groups.count == 2 {
                pair = (groups[0], groups[1])
                break
            }
        }
        guard let (rawA, rawB) = pair,
              let from = LiveVisualCities.lookup(rawA),
              let to = LiveVisualCities.lookup(rawB),
              from.name != to.name else {
            return nil
        }
        let km = LiveVisualCities.haversineKilometers(
            lat1: from.latitude,
            lon1: from.longitude,
            lat2: to.latitude,
            lon2: to.longitude
        )
        let miles = km * 0.6213711922
        let kmText = formatGroupedDistance(km)
        let milesText = formatGroupedDistance(miles)
        let model = CityDistance(
            fromName: from.name,
            fromLatitude: from.latitude,
            fromLongitude: from.longitude,
            toName: to.name,
            toLatitude: to.latitude,
            toLongitude: to.longitude,
            kilometers: km,
            miles: miles
        )
        return LiveVisualCard(
            kind: .distance(model),
            answerText: "\(kmText) km (\(milesText) miles) between \(from.name) and \(to.name).",
            note: "Calculated on this device",
            headline: "\(kmText) km",
            subtitle: "\(milesText) miles",
            detail: "\(from.name) ↔ \(to.name)"
        )
    }

    // MARK: - 6. 2D / 3D Function Plot

    private static func parsePlot(_ text: String) -> LiveVisualCard? {
        guard let groups = regexGroups(
            #"^(3d\s+plot|plot\s+3d|plot|graph)\s+((?:(?:y|z|f\s*\(\s*x(?:\s*,\s*y)?\s*\))\s*=\s*)?)(.+)$"#,
            text
        ), groups.count == 3 else {
            return nil
        }
        let command = groups[0].lowercased()
        let lhsCue = groups[1].lowercased()
        let exprRaw = groups[2].trimmingCharacters(in: .whitespaces)
        guard !exprRaw.isEmpty, exprRaw.count <= 120 else { return nil }
        guard let ast = PlotExpression.parse(exprRaw) else { return nil }
        let usesX = ast.usesVariable("x")
        let usesY = ast.usesVariable("y")
        guard usesX || usesY else { return nil }

        let explicit3D = command.contains("3d") || lhsCue.contains("z") || lhsCue.contains(",")
        let is3D = usesY || explicit3D
        let hasTrig = ast.usesTrig
        let domainMax = hasTrig ? 2.0 * Double.pi : 4.0
        let domainMin = -domainMax
        let domainLabel = hasTrig ? "-2π, 2π" : "-4, 4"

        // Odd grid sizes guarantee x = 0 (and y = 0) are always sampled exactly.
        let gridSize = is3D ? 23 : 121
        var samples: [Double?] = []
        samples.reserveCapacity(is3D ? gridSize * gridSize : gridSize)
        var finiteValues: [Double] = []

        if is3D {
            for iy in 0..<gridSize {
                let fy = Double(iy) / Double(gridSize - 1)
                let y = domainMin + fy * (domainMax - domainMin)
                for ix in 0..<gridSize {
                    let fx = Double(ix) / Double(gridSize - 1)
                    let x = domainMin + fx * (domainMax - domainMin)
                    let raw = ast.evaluate(x: x, y: y)
                    if raw.isFinite && abs(raw) <= 1e6 {
                        samples.append(raw)
                        finiteValues.append(raw)
                    } else {
                        samples.append(nil)
                    }
                }
            }
        } else {
            for ix in 0..<gridSize {
                let fx = Double(ix) / Double(gridSize - 1)
                let x = domainMin + fx * (domainMax - domainMin)
                let raw = ast.evaluate(x: x, y: 0)
                if raw.isFinite && abs(raw) <= 1e6 {
                    samples.append(raw)
                    finiteValues.append(raw)
                } else {
                    samples.append(nil)
                }
            }
        }

        let totalCount = is3D ? gridSize * gridSize : gridSize
        guard finiteValues.count * 5 >= totalCount,
              let actualMin = finiteValues.min(),
              let actualMax = finiteValues.max() else { return nil }

        // Detect interior discontinuities before deciding whether to compress
        // display bounds, so smooth scaled peaks remain fully visible while
        // true poles still break cleanly and compress outliers.
        let sorted = finiteValues.sorted()
        let p5 = sorted[Int(Double(sorted.count - 1) * 0.05)]
        let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
        let iqr = max(p95 - p5, 1.0)
        let actualSpan = max(actualMax - actualMin, 1e-6)

        var detectedBreaks: [Int] = []
        let probes = [0.05, 0.2, 0.35, 0.5, 0.65, 0.8, 0.95]
        func intervalBreaks(v0: Double, v1: Double, x0: Double, x1: Double, y: Double) -> Bool {
            let jump = abs(v1 - v0)
            let signFlip = v0 * v1 < 0
            let endMax = max(abs(v0), abs(v1))
            let suspicious = jump > 0.35 * actualSpan || jump > 4.0 * iqr || (signFlip && endMax > 2.0)
            guard suspicious else { return false }

            var pts: [(Double, Double)] = [(x0, v0)]
            pts.reserveCapacity(probes.count + 2)
            for t in probes {
                let px = x0 + (x1 - x0) * t
                let m = ast.evaluate(x: px, y: y)
                if !m.isFinite || abs(m) > 1e6 { return true }
                pts.append((px, m))
            }
            pts.append((x1, v1))

            if signFlip {
                for i in 0..<(pts.count - 1) {
                    var a = pts[i].0, va = pts[i].1
                    var b = pts[i + 1].0, vb = pts[i + 1].1
                    guard va * vb <= 0 else { continue }
                    for _ in 0..<10 {
                        let mid = 0.5 * (a + b)
                        let vm = ast.evaluate(x: mid, y: y)
                        if !vm.isFinite || abs(vm) > 1e6 { return true }
                        if va * vm <= 0 {
                            b = mid
                            vb = vm
                        } else {
                            a = mid
                            va = vm
                        }
                    }
                    let maxEnd = max(abs(va), abs(vb))
                    if maxEnd > max(endMax * 2.0, 20.0 * iqr)
                        || (abs(vb - va) > max(0.5 * jump, 2.0 * iqr) && maxEnd > 0.25 * endMax) {
                        return true
                    }
                }
                return false
            }

            let spikeThreshold = endMax * 1.5 + iqr
            var bestIdx = -1
            var bestMag = spikeThreshold
            for i in 1..<(pts.count - 1) {
                let mag = abs(pts[i].1)
                if mag > bestMag {
                    bestMag = mag
                    bestIdx = i
                }
            }
            guard bestIdx > 0 else { return false }

            var a = pts[bestIdx - 1].0
            var b = pts[bestIdx + 1].0
            var prevPeak = bestMag
            var curPeak = bestMag
            for _ in 0..<10 {
                let m1 = a + (b - a) / 3.0
                let m2 = b - (b - a) / 3.0
                let v1 = ast.evaluate(x: m1, y: y)
                let v2 = ast.evaluate(x: m2, y: y)
                if !v1.isFinite || abs(v1) > 1e6 || !v2.isFinite || abs(v2) > 1e6 { return true }
                let a1 = abs(v1), a2 = abs(v2)
                prevPeak = curPeak
                if a1 > a2 {
                    b = m2
                    curPeak = max(curPeak, a1)
                } else {
                    a = m1
                    curPeak = max(curPeak, a2)
                }
            }
            return curPeak > max(endMax * 20.0, 100.0 * iqr) && prevPeak > 0 && curPeak > prevPeak * 1.5
        }
        if is3D {
            for iy in 0..<gridSize {
                let fy = Double(iy) / Double(gridSize - 1)
                let y = domainMin + fy * (domainMax - domainMin)
                for ix in 0..<(gridSize - 1) {
                    let i0 = iy * gridSize + ix
                    if let v0 = samples[i0], let v1 = samples[i0 + 1] {
                        let x0 = domainMin + (Double(ix) / Double(gridSize - 1)) * (domainMax - domainMin)
                        let x1 = domainMin + (Double(ix + 1) / Double(gridSize - 1)) * (domainMax - domainMin)
                        if intervalBreaks(v0: v0, v1: v1, x0: x0, x1: x1, y: y) {
                            detectedBreaks.append(i0)
                        }
                    }
                }
            }
        } else {
            for ix in 0..<(gridSize - 1) {
                if let v0 = samples[ix], let v1 = samples[ix + 1] {
                    let x0 = domainMin + (Double(ix) / Double(gridSize - 1)) * (domainMax - domainMin)
                    let x1 = domainMin + (Double(ix + 1) / Double(gridSize - 1)) * (domainMax - domainMin)
                    if intervalBreaks(v0: v0, v1: v1, x0: x0, x1: x1, y: 0) {
                        detectedBreaks.append(ix)
                    }
                }
            }
        }

        let hasDiscontinuity = samples.contains(where: { $0 == nil }) || !detectedBreaks.isEmpty
        var minVal: Double
        var maxVal: Double
        if hasDiscontinuity && actualSpan > 50.0 && actualSpan > 20.0 * iqr {
            minVal = max(actualMin, p5 - 4.0 * iqr)
            maxVal = min(actualMax, p95 + 4.0 * iqr)
        } else {
            minVal = actualMin
            maxVal = actualMax
        }
        if maxVal - minVal < 1e-6 {
            minVal -= 1.0
            maxVal += 1.0
        }

        let normalized = exprRaw
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
        let axisLabel = is3D ? "z" : "y"
        let rangeNote: String
        if minVal > 0 || maxVal < 0 {
            rangeNote = " · \(axisLabel) ∈ [\(formatUnitNumber(minVal)), \(formatUnitNumber(maxVal))]"
        } else {
            rangeNote = ""
        }
        let subtitle = (is3D
            ? "3D surface · x, y ∈ [\(domainLabel)]"
            : "2D curve · x ∈ [\(domainLabel)]") + rangeNote
        let plot = FunctionPlot(
            expression: normalized,
            is3D: is3D,
            domainMin: domainMin,
            domainMax: domainMax,
            gridSize: gridSize,
            samples: samples,
            minValue: minVal,
            maxValue: maxVal,
            breaks: detectedBreaks.isEmpty ? nil : detectedBreaks
        )
        return LiveVisualCard(
            kind: .plot(plot),
            answerText: is3D
                ? "Plotted 3D surface z = \(normalized) for x, y in [\(domainLabel)]."
                : "Plotted y = \(normalized) for x in [\(domainLabel)].",
            note: "Plotted on this device",
            headline: normalized,
            subtitle: subtitle
        )
    }

    private indirect enum PlotExpression {
        case number(Double)
        case variable(String)
        case negate(PlotExpression)
        case binary(String, PlotExpression, PlotExpression)
        case call(String, PlotExpression)

        var usesTrig: Bool {
            switch self {
            case .number, .variable: return false
            case .negate(let inner): return inner.usesTrig
            case .binary(_, let lhs, let rhs): return lhs.usesTrig || rhs.usesTrig
            case .call(let fn, let inner):
                return ["sin", "cos", "tan", "asin", "acos", "atan"].contains(fn) || inner.usesTrig
            }
        }

        func usesVariable(_ name: String) -> Bool {
            switch self {
            case .number: return false
            case .variable(let v): return v == name
            case .negate(let inner), .call(_, let inner): return inner.usesVariable(name)
            case .binary(_, let lhs, let rhs): return lhs.usesVariable(name) || rhs.usesVariable(name)
            }
        }

        func evaluate(x: Double, y: Double) -> Double {
            switch self {
            case .number(let value): return value
            case .variable(let name): return name == "y" ? y : x
            case .negate(let inner): return -inner.evaluate(x: x, y: y)
            case .binary(let op, let lhs, let rhs):
                let a = lhs.evaluate(x: x, y: y)
                let b = rhs.evaluate(x: x, y: y)
                switch op {
                case "+": return a + b
                case "-": return a - b
                case "*": return a * b
                case "/": return abs(b) < 1e-6 ? .nan : a / b
                case "^": return pow(a, b)
                default: return .nan
                }
            case .call(let fn, let inner):
                let v = inner.evaluate(x: x, y: y)
                switch fn {
                case "sin": return sin(v)
                case "cos": return cos(v)
                case "tan":
                    let c = cos(v)
                    return abs(c) < 0.05 ? .nan : sin(v) / c
                case "asin": return (v >= -1 && v <= 1) ? asin(v) : .nan
                case "acos": return (v >= -1 && v <= 1) ? acos(v) : .nan
                case "atan": return atan(v)
                case "sinh": return sinh(v)
                case "cosh": return cosh(v)
                case "tanh": return tanh(v)
                case "sqrt": return v >= 0 ? sqrt(v) : .nan
                case "abs": return abs(v)
                case "ln": return v > 0 ? log(v) : .nan
                case "log", "log10": return v > 0 ? log10(v) : .nan
                case "exp": return v > 20 ? .nan : exp(v)
                case "floor": return floor(v)
                case "ceil": return ceil(v)
                case "round": return v.rounded()
                default: return .nan
                }
            }
        }

        private enum Token: Equatable {
            case number(Double)
            case ident(String)
            case plus, minus, star, slash, caret, lparen, rparen
        }

        static let allowedFunctions: Set<String> = [
            "sin", "cos", "tan", "asin", "acos", "atan",
            "sinh", "cosh", "tanh", "sqrt", "abs",
            "ln", "log", "log10", "exp", "floor", "ceil", "round"
        ]

        static func parse(_ source: String) -> PlotExpression? {
            let normalized = source
                .replacingOccurrences(of: "×", with: "*")
                .replacingOccurrences(of: "÷", with: "/")
                .replacingOccurrences(of: "−", with: "-")
                .replacingOccurrences(of: "–", with: "-")
                .replacingOccurrences(of: "π", with: "pi")
            let chars = Array(normalized)
            var tokens: [Token] = []
            var i = 0
            while i < chars.count {
                if tokens.count >= 128 { return nil }
                let ch = chars[i]
                if ch.isWhitespace { i += 1; continue }
                if ch.isNumber || (ch == "." && i + 1 < chars.count && chars[i + 1].isNumber) {
                    var num = ""
                    var hasDot = false
                    while i < chars.count {
                        let c = chars[i]
                        if c.isNumber {
                            num.append(c); i += 1
                        } else if c == "." && !hasDot {
                            hasDot = true; num.append(c); i += 1
                        } else if (c == "e" || c == "E") && i + 1 < chars.count {
                            let next = chars[i + 1]
                            if next.isNumber || ((next == "+" || next == "-") && i + 2 < chars.count && chars[i + 2].isNumber) {
                                num.append(c); i += 1
                                if chars[i] == "+" || chars[i] == "-" {
                                    num.append(chars[i]); i += 1
                                }
                            } else {
                                break
                            }
                        } else {
                            break
                        }
                    }
                    guard let val = Double(num), val.isFinite else { return nil }
                    tokens.append(.number(val))
                    continue
                }
                if ch.isLetter {
                    var ident = ""
                    while i < chars.count && (chars[i].isLetter || chars[i].isNumber) {
                        ident.append(chars[i]); i += 1
                    }
                    tokens.append(.ident(ident.lowercased()))
                    continue
                }
                switch ch {
                case "+": tokens.append(.plus)
                case "-": tokens.append(.minus)
                case "*": tokens.append(.star)
                case "/": tokens.append(.slash)
                case "^": tokens.append(.caret)
                case "(": tokens.append(.lparen)
                case ")": tokens.append(.rparen)
                default: return nil
                }
                i += 1
            }
            guard !tokens.isEmpty else { return nil }
            var parser = Parser(tokens: tokens)
            guard let expr = parser.parseExpression(depth: 0), parser.index == tokens.count else {
                return nil
            }
            return expr
        }

        private struct Parser {
            let tokens: [Token]
            var index = 0
            var nodeCount = 0

            var current: Token? { index < tokens.count ? tokens[index] : nil }

            mutating func bump() -> Bool {
                nodeCount += 1
                return nodeCount <= 128
            }

            mutating func parseExpression(depth: Int) -> PlotExpression? {
                guard depth <= 16, var lhs = parseTerm(depth: depth) else { return nil }
                while let tok = current, tok == .plus || tok == .minus {
                    index += 1
                    guard let rhs = parseTerm(depth: depth), bump() else { return nil }
                    lhs = .binary(tok == .plus ? "+" : "-", lhs, rhs)
                }
                return lhs
            }

            mutating func parseTerm(depth: Int) -> PlotExpression? {
                guard depth <= 16, var lhs = parseUnary(depth: depth) else { return nil }
                while let tok = current {
                    if tok == .star || tok == .slash {
                        index += 1
                        guard let rhs = parseUnary(depth: depth), bump() else { return nil }
                        lhs = .binary(tok == .star ? "*" : "/", lhs, rhs)
                    } else if tok == .lparen {
                        guard let rhs = parseUnary(depth: depth), bump() else { return nil }
                        lhs = .binary("*", lhs, rhs)
                    } else if case .ident = tok {
                        guard let rhs = parseUnary(depth: depth), bump() else { return nil }
                        lhs = .binary("*", lhs, rhs)
                    } else {
                        break
                    }
                }
                return lhs
            }

            mutating func parseUnary(depth: Int) -> PlotExpression? {
                guard depth <= 16 else { return nil }
                if current == .minus {
                    index += 1
                    guard let inner = parseUnary(depth: depth + 1), bump() else { return nil }
                    return .negate(inner)
                }
                if current == .plus {
                    index += 1
                    return parseUnary(depth: depth + 1)
                }
                return parsePower(depth: depth)
            }

            mutating func parsePower(depth: Int) -> PlotExpression? {
                guard depth <= 16, let base = parsePrimary(depth: depth) else { return nil }
                if current == .caret {
                    index += 1
                    guard let exp = parseUnary(depth: depth + 1), bump() else { return nil }
                    return .binary("^", base, exp)
                }
                return base
            }

            mutating func parsePrimary(depth: Int) -> PlotExpression? {
                guard depth <= 16, let tok = current else { return nil }
                switch tok {
                case .number(let val):
                    index += 1
                    guard bump() else { return nil }
                    return .number(val)
                case .lparen:
                    index += 1
                    guard let inner = parseExpression(depth: depth + 1), current == .rparen else { return nil }
                    index += 1
                    return inner
                case .ident(let name):
                    index += 1
                    if name == "x" || name == "y" {
                        guard bump() else { return nil }
                        return .variable(name)
                    }
                    if name == "pi" {
                        guard bump() else { return nil }
                        return .number(Double.pi)
                    }
                    if name == "e" {
                        guard bump() else { return nil }
                        return .number(LiveVisualCard.euler)
                    }
                    guard PlotExpression.allowedFunctions.contains(name),
                          current == .lparen else { return nil }
                    index += 1
                    guard let arg = parseExpression(depth: depth + 1), current == .rparen, bump() else {
                        return nil
                    }
                    index += 1
                    return .call(name, arg)
                default:
                    return nil
                }
            }
        }
    }

    // MARK: - 7. Color Swatch

    private static let namedColors: [(name: String, hex: String, isSingleWord: Bool)] = [
        // Multi-word colors (safe to trigger without extra cue)
        ("sunset orange", "#FF6430", false),
        ("burnt orange", "#CC5500", false),
        ("sky blue", "#56B4E9", false),
        ("ocean blue", "#006994", false),
        ("midnight blue", "#191970", false),
        ("navy blue", "#0B1F4D", false),
        ("royal blue", "#4169E1", false),
        ("baby blue", "#89CFF0", false),
        ("cobalt blue", "#0047AB", false),
        ("powder blue", "#B0E0E6", false),
        ("slate blue", "#6A5ACD", false),
        ("steel blue", "#4682B4", false),
        ("electric blue", "#007FFF", false),
        ("deep blue", "#0A2463", false),
        ("forest green", "#228B22", false),
        ("sage green", "#8A9A5B", false),
        ("olive green", "#6B8E23", false),
        ("emerald green", "#10B981", false),
        ("mint green", "#98FF98", false),
        ("lime green", "#32CD32", false),
        ("sea green", "#2E8B57", false),
        ("moss green", "#556B2F", false),
        ("pine green", "#01796F", false),
        ("dark green", "#0F4C3A", false),
        ("cherry red", "#C41E3A", false),
        ("crimson red", "#DC143C", false),
        ("ruby red", "#9B111E", false),
        ("blood red", "#8A0303", false),
        ("brick red", "#B22222", false),
        ("hot pink", "#FF69B4", false),
        ("blush pink", "#FE828C", false),
        ("dusty rose", "#C08081", false),
        ("rose gold", "#B76E79", false),
        ("deep purple", "#4B0082", false),
        ("royal purple", "#6B21A8", false),
        ("golden yellow", "#FFDF00", false),
        ("lemon yellow", "#FFF44F", false),
        ("mustard yellow", "#D4A017", false),
        ("warm white", "#FAF3E0", false),
        ("off white", "#F5F5F0", false),
        ("charcoal gray", "#36454F", false),
        ("charcoal grey", "#36454F", false),
        ("slate gray", "#708090", false),
        ("slate grey", "#708090", false),
        ("warm gray", "#8E8B82", false),
        ("warm grey", "#8E8B82", false),
        ("keel ink", "#0A1112", false),
        ("keel jade", "#36B394", false),
        ("keel rust", "#DC7648", false),
        ("keel paper", "#F7F3E9", false),
        ("nordic blue", "#1D4E89", false),
        ("arctic blue", "#A8DADC", false),
        ("terra cotta", "#E2725B", false),
        ("terracotta", "#E2725B", false),
        // Single-word colors (require cue like "color blue" or a modifier like "blue, darker")
        ("jade", "#36B394", true),
        ("rust", "#DC7648", true),
        ("paper", "#F7F3E9", true),
        ("ink", "#0A1112", true),
        ("coral", "#FF7F50", true),
        ("salmon", "#FA8072", true),
        ("peach", "#FFCBA4", true),
        ("amber", "#FFBF00", true),
        ("gold", "#D4AF37", true),
        ("orange", "#FF7A00", true),
        ("tangerine", "#F28500", true),
        ("apricot", "#FBCEB1", true),
        ("red", "#E03131", true),
        ("crimson", "#DC143C", true),
        ("scarlet", "#FF2400", true),
        ("burgundy", "#800020", true),
        ("maroon", "#800000", true),
        ("rose", "#FF007F", true),
        ("pink", "#F472B6", true),
        ("magenta", "#D946EF", true),
        ("fuchsia", "#E879F9", true),
        ("purple", "#7C3AED", true),
        ("violet", "#8B5CF6", true),
        ("indigo", "#4F46E5", true),
        ("lavender", "#B57EDC", true),
        ("plum", "#8E4585", true),
        ("lilac", "#C8A2C8", true),
        ("blue", "#2563EB", true),
        ("navy", "#0B1F4D", true),
        ("azure", "#007FFF", true),
        ("cobalt", "#0047AB", true),
        ("cyan", "#06B6D4", true),
        ("aqua", "#00FFFF", true),
        ("teal", "#0D9488", true),
        ("turquoise", "#40E0D0", true),
        ("mint", "#6EE7B7", true),
        ("emerald", "#10B981", true),
        ("green", "#16A34A", true),
        ("sage", "#8A9A5B", true),
        ("olive", "#808000", true),
        ("lime", "#84CC16", true),
        ("chartreuse", "#7FFF00", true),
        ("yellow", "#FACC15", true),
        ("mustard", "#D4A017", true),
        ("ochre", "#CC7722", true),
        ("bronze", "#CD7F32", true),
        ("copper", "#B87333", true),
        ("brown", "#8B5A2B", true),
        ("espresso", "#3B2418", true),
        ("chocolate", "#7B3F00", true),
        ("beige", "#E8DEC8", true),
        ("sand", "#C2B280", true),
        ("cream", "#FFFDD0", true),
        ("ivory", "#FFFFF0", true),
        ("white", "#FFFFFF", true),
        ("silver", "#C0C0C0", true),
        ("gray", "#6B7280", true),
        ("grey", "#6B7280", true),
        ("slate", "#64748B", true),
        ("charcoal", "#36454F", true),
        ("black", "#111111", true),
    ].sorted { $0.name.count > $1.name.count }

    private static func parseColor(_ text: String) -> LiveVisualCard? {
        var working = text.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        var hasCue = false
        if let cueMatch = regexGroups(#"^(?:color|colour|hex|swatch)(?:\s+of|\s*:)?\s+(.+)$"#, working)?.first {
            working = cueMatch.trimmingCharacters(in: .whitespaces)
            hasCue = true
        }

        var baseHex: String?
        var baseName: String?
        var isSingleWord = false
        var modifierTail = ""
        var prefixTail = ""

        func matchBase(_ candidate: String) -> (hex: String, name: String, singleWord: Bool, tail: String)? {
            let candidateLower = candidate.lowercased()
            if let hexMatch = regexGroups(#"^(#[0-9a-fA-F]{6}|#[0-9a-fA-F]{3})(?:[\s,]+(.+))?$"#, candidate) {
                let normalized = normalizeHex(hexMatch[0])
                return (normalized, normalized, false, hexMatch[1])
            }
            for entry in namedColors {
                if candidateLower == entry.name {
                    return (entry.hex, entry.name.capitalized, entry.isSingleWord, "")
                }
                if candidateLower.hasPrefix(entry.name) {
                    let afterIndex = candidateLower.index(candidateLower.startIndex, offsetBy: entry.name.count)
                    let nextChar = candidateLower[afterIndex]
                    if nextChar == " " || nextChar == "," {
                        let tail = String(candidate[afterIndex...]).trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
                        return (entry.hex, entry.name.capitalized, entry.isSingleWord, tail)
                    }
                }
            }
            return nil
        }

        if let matched = matchBase(working) {
            baseHex = matched.hex
            baseName = matched.name
            isSingleWord = matched.singleWord
            modifierTail = matched.tail
        } else {
            // Allow prefix modifiers like "muted green" or "slightly darker blue".
            let words = working.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if words.count >= 2 {
                for split in 1..<words.count {
                    let prefix = words[0..<split].joined(separator: " ")
                    let rest = words[split...].joined(separator: " ")
                    if let matched = matchBase(rest) {
                        prefixTail = prefix
                        baseHex = matched.hex
                        baseName = matched.name
                        isSingleWord = matched.singleWord
                        modifierTail = matched.tail
                        break
                    }
                }
            }
        }

        guard let hex = baseHex,
              let name = baseName,
              let rgb = parseHexRGB(hex) else {
            return nil
        }

        var (h, s, l) = rgbToHSL(r: rgb.0, g: rgb.1, b: rgb.2)
        var appliedModifiers: [String] = []
        let combinedModifiers = [prefixTail, modifierTail]
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        if !combinedModifiers.isEmpty {
            let cleaned = combinedModifiers
                .lowercased()
                .replacingOccurrences(of: ",", with: " ")
                .replacingOccurrences(of: "but", with: " ")
                .replacingOccurrences(of: "and", with: " ")
                .replacingOccurrences(of: "a bit", with: " slightly ")
                .replacingOccurrences(of: "a little", with: " slightly ")
                .replacingOccurrences(of: "little", with: " slightly ")
            let words = cleaned.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            var scale = 1.0
            var direction = 1.0
            var pendingDirection: String?
            for word in words {
                switch word {
                case "slightly":
                    scale = 0.5
                case "much", "very", "really", "way", "far":
                    scale = 1.45
                case "more":
                    direction = 1.0
                    pendingDirection = "more"
                case "less":
                    direction = -1.0
                    pendingDirection = "less"
                case "darker", "dark", "deeper", "deep":
                    l = max(0.03, min(0.97, l - 0.18 * scale * direction))
                    appliedModifiers.append(pendingDirection.map { "\($0) \(word)" } ?? word)
                    scale = 1.0; direction = 1.0; pendingDirection = nil
                case "lighter", "light", "brighter", "paler", "pale":
                    l = max(0.03, min(0.97, l + 0.16 * scale * direction))
                    appliedModifiers.append(pendingDirection.map { "\($0) \(word)" } ?? word)
                    scale = 1.0; direction = 1.0; pendingDirection = nil
                case "warmer", "warm":
                    if direction >= 0 {
                        h = shiftHue(toward: 22.0, from: h, amount: 0.35 * scale)
                    } else {
                        h = shiftHue(toward: 212.0, from: h, amount: 0.35 * scale)
                    }
                    appliedModifiers.append(pendingDirection.map { "\($0) \(word)" } ?? word)
                    scale = 1.0; direction = 1.0; pendingDirection = nil
                case "cooler", "cool", "colder":
                    if direction >= 0 {
                        h = shiftHue(toward: 212.0, from: h, amount: 0.35 * scale)
                    } else {
                        h = shiftHue(toward: 22.0, from: h, amount: 0.35 * scale)
                    }
                    appliedModifiers.append(pendingDirection.map { "\($0) \(word)" } ?? word)
                    scale = 1.0; direction = 1.0; pendingDirection = nil
                case "vivid", "vibrant", "saturated", "richer", "neon":
                    s = max(0.08, min(1.0, s + 0.25 * scale * direction))
                    appliedModifiers.append(pendingDirection.map { "\($0) \(word)" } ?? word)
                    scale = 1.0; direction = 1.0; pendingDirection = nil
                case "muted", "soft", "pastel", "desaturated", "dusty":
                    s = max(0.08, min(1.0, s - 0.28 * scale * direction))
                    if word == "pastel" && direction > 0 { l = min(0.88, max(l, 0.78)) }
                    appliedModifiers.append(pendingDirection.map { "\($0) \(word)" } ?? word)
                    scale = 1.0; direction = 1.0; pendingDirection = nil
                default:
                    // Unrecognized prose word (e.g. "orange juice recipe") -> not a color swatch.
                    return nil
                }
            }
            guard pendingDirection == nil, !appliedModifiers.isEmpty else { return nil }
        }

        // Single-word colors only trigger with a cue ("color blue") or modifier ("blue, darker").
        if isSingleWord && !hasCue && appliedModifiers.isEmpty {
            return nil
        }

        let (r, g, b) = hslToRGB(h: h, s: s, l: l)
        let r255 = Int((r * 255.0).rounded())
        let g255 = Int((g * 255.0).rounded())
        let b255 = Int((b * 255.0).rounded())
        let finalHex = String(format: "#%02X%02X%02X", locale: posix, r255, g255, b255)
        let baseLum = relativeLuminance(r: r, g: g, b: b)
        let stopLum = relativeLuminance(r: max(0, r * 0.82), g: max(0, g * 0.82), b: max(0, b * 0.82))
        let darkTextLum = relativeLuminance(r: 0.06, g: 0.07, b: 0.08)
        let whiteContrast = min(contrastRatio(1.0, baseLum), contrastRatio(1.0, stopLum))
        let darkContrast = min(contrastRatio(darkTextLum, baseLum), contrastRatio(darkTextLum, stopLum))
        let prefersDarkText = darkContrast >= whiteContrast
        let motif = ((h <= 55.0 || h >= 330.0) && s >= 0.35) ? "sun" : "wave"
        let displayName = appliedModifiers.isEmpty ? name : "\(name), \(appliedModifiers.joined(separator: " "))"
        let detail = String(
            format: "RGB %d, %d, %d · HSL %d°, %d%%, %d%%",
            locale: posix,
            r255, g255, b255,
            Int(h.rounded()), Int((s * 100.0).rounded()), Int((l * 100.0).rounded())
        )
        let swatch = ColorSwatch(
            name: displayName,
            hex: finalHex,
            red: r,
            green: g,
            blue: b,
            hue: h,
            saturation: s,
            lightness: l,
            prefersDarkText: prefersDarkText,
            motif: motif
        )
        return LiveVisualCard(
            kind: .color(swatch),
            answerText: "\(finalHex) — \(displayName) (RGB \(r255), \(g255), \(b255))",
            note: "Color swatch",
            headline: finalHex,
            subtitle: displayName,
            detail: detail
        )
    }

    private static func normalizeHex(_ raw: String) -> String {
        let chars = Array(raw.dropFirst().uppercased())
        if chars.count == 3 {
            return "#" + chars.map { "\($0)\($0)" }.joined()
        }
        return "#" + String(chars)
    }

    private static func parseHexRGB(_ hex: String) -> (Double, Double, Double)? {
        guard hex.count == 7, hex.hasPrefix("#") else { return nil }
        let body = hex.dropFirst()
        guard let value = UInt32(body, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return (r, g, b)
    }

    private static func rgbToHSL(r: Double, g: Double, b: Double) -> (Double, Double, Double) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC
        let l = (maxC + minC) * 0.5
        if delta < 1e-6 { return (0, 0, l) }
        let s = l > 0.5 ? delta / (2.0 - maxC - minC) : delta / (maxC + minC)
        var h: Double
        if maxC == r {
            h = (g - b) / delta + (g < b ? 6.0 : 0.0)
        } else if maxC == g {
            h = (b - r) / delta + 2.0
        } else {
            h = (r - g) / delta + 4.0
        }
        h *= 60.0
        return (h, s, l)
    }

    private static func hslToRGB(h: Double, s: Double, l: Double) -> (Double, Double, Double) {
        let clampedS = max(0, min(1, s))
        let clampedL = max(0, min(1, l))
        let c = (1.0 - abs(2.0 * clampedL - 1.0)) * clampedS
        let hPrime = (h.truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0) / 60.0
        let x = c * (1.0 - abs(hPrime.truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = clampedL - c * 0.5
        let (r1, g1, b1): (Double, Double, Double)
        switch Int(hPrime) {
        case 0: (r1, g1, b1) = (c, x, 0)
        case 1: (r1, g1, b1) = (x, c, 0)
        case 2: (r1, g1, b1) = (0, c, x)
        case 3: (r1, g1, b1) = (0, x, c)
        case 4: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        return (max(0, min(1, r1 + m)), max(0, min(1, g1 + m)), max(0, min(1, b1 + m)))
    }

    private static func shiftHue(toward target: Double, from current: Double, amount: Double) -> Double {
        var delta = (target - current).truncatingRemainder(dividingBy: 360.0)
        if delta > 180.0 { delta -= 360.0 }
        if delta < -180.0 { delta += 360.0 }
        let shifted = current + delta * amount
        return (shifted.truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    private static func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private static func contrastRatio(_ l1: Double, _ l2: Double) -> Double {
        let hi = max(l1, l2)
        let lo = min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    // MARK: - Stable Live Preview Helpers

    private static let clockExcludedWords: Set<String> = [
        "and", "or", "but", "weather", "flight", "distance", "for",
        "tomorrow", "yesterday", "tonight", "today", "dinner", "lunch", "breakfast"
    ]

    private static let clockNonFinalExcludedWords: Set<String> = [
        "to", "at"
    ]

    private static func previewWorldClock(
        _ text: String,
        previous: LiveVisualCard?,
        now: Date,
        localTimeZone: TimeZone
    ) -> LiveVisualCard? {
        let lower = text.lowercased()
        let stemPrefixes = [
            "what time", "what time i", "what time is", "what time is i",
            "what time is it", "what time is it i", "what time is it in",
            "what's the time", "what’s the time", "current time", "current time i", "current time in",
            "time i", "time in"
        ]
        let matchesStem = stemPrefixes.contains(lower)
        let cityTail: String?
        if let g = regexGroups(#"^(?:what\s+time(?:\s+is(?:\s+it)?)?|current\s+time|time)\s+in\s+([a-zA-ZÀ-ÿ ,.'’-]{0,28})$"#, text)?.first {
            cityTail = g
        } else {
            cityTail = nil
        }
        guard matchesStem || cityTail != nil else { return nil }
        if let tail = cityTail {
            let trimmedTail = tail.trimmingCharacters(in: .whitespaces)
            let words = LiveVisualCities.normalize(trimmedTail).split(separator: " ").map(String.init)
            for (idx, word) in words.enumerated() {
                if clockExcludedWords.contains(word) { return nil }
                if idx < words.count - 1 && clockNonFinalExcludedWords.contains(word) { return nil }
            }
            if !trimmedTail.isEmpty && !LiveVisualCities.hasTimeZonePrefix(trimmedTail) {
                return nil
            }
        }
        if let previous, case .worldClock = previous.kind {
            return previous
        }
        let state = worldClockState(cityName: nil, timeZone: localTimeZone, now: now, localTimeZone: localTimeZone)
        return LiveVisualCard(
            kind: .worldClock(state),
            answerText: "\(state.formattedTime) where you are (\(state.utcOffsetLabel)).",
            note: "Clock on this device",
            headline: state.formattedTime,
            subtitle: "where you are",
            detail: state.utcOffsetLabel
        )
    }

    private static let billKeywords: [String] = Array(allowedBillLabels) + [
        "people", "person", "ways", "friends", "guests", "ppl", "pax",
        "tip", "split", "between", "among", "with", "and", "for", "plus", "by", "on"
    ]

    private static func previewBillSplit(_ text: String) -> LiveVisualCard? {
        var working = text
        let hasSplitLead = regexGroups(#"^split\s+(?:a\s+|the\s+)?(.*)$"#, working) != nil
        if let stripped = regexGroups(#"^split\s+(?:a\s+|the\s+)?(.*)$"#, working)?.first {
            working = stripped
        }
        guard let head = regexGroups(
            #"^(?:([\$€£¥])\s*)?(\d{1,7},\d{2}|\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)(?:\s*(usd|eur|gbp|jpy))?(?=$|\s|\/|,\s|,)(.*)$"#,
            working
        ) else { return nil }
        let leadSym = currencySymbol(from: head[0])
        let trailSym = currencySymbol(from: head[2])
        if let leadSym, let trailSym, leadSym != trailSym { return nil }
        guard let sym = leadSym ?? trailSym else { return nil }
        let baseAmount = "\(sym)\(head[1])"
        let remainder = head[3]

        let rawPieces = remainder
            .replacingOccurrences(of: "/", with: ",")
            .replacingOccurrences(of: "+", with: " plus ")
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        // Every word in the remainder must be a bill number, percent, or prefix of a bill keyword.
        for (pIdx, piece) in rawPieces.enumerated() {
            if piece.isEmpty { continue }
            let isLastPiece = pIdx == rawPieces.count - 1
            let tokens = piece.split(whereSeparator: { $0.isWhitespace }).map { $0.lowercased() }
            for (tIdx, tok) in tokens.enumerated() {
                let isLastToken = isLastPiece && tIdx == tokens.count - 1
                if regexGroups(#"^(\d{1,3}(?:\.\d{0,2})?%?)$"#, tok) != nil { continue }
                let matchesExact = billKeywords.contains(tok)
                let matchesPrefix = isLastToken && billKeywords.contains(where: { $0.hasPrefix(tok) })
                guard matchesExact || matchesPrefix else { return nil }
            }
        }

        // Walk backward token by token so completed shares/tips never snap back mid-word.
        let lead = hasSplitLead ? "split " : ""
        let trimmedRemainder = remainder.trimmingCharacters(in: .whitespaces)
        if !trimmedRemainder.isEmpty {
            let tokens = trimmedRemainder.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            for count in stride(from: tokens.count, through: 1, by: -1) {
                var slice = tokens.prefix(count).joined(separator: " ")
                while let last = slice.last, ",/+".contains(last) || last.isWhitespace {
                    slice.removeLast()
                }
                guard !slice.isEmpty else { continue }
                if let parsed = parseBillSplit(lead + baseAmount + " " + slice) {
                    return parsed
                }
                if !lead.isEmpty, let parsed = parseBillSplit(baseAmount + " " + slice) {
                    return parsed
                }
            }
        }
        return parseBillSplit(baseAmount)
    }

    private static let plotAllowedTokenWords: [String] = Array(PlotExpression.allowedFunctions) + ["pi"]

    private static func previewPlot(_ text: String, previous: LiveVisualCard?) -> LiveVisualCard? {
        guard let previous, case .plot = previous.kind else { return nil }
        guard let groups = regexGroups(
            #"^(?:3d\s+plot|plot\s+3d|plot|graph)\s+(?:(?:y|z|f\s*\(\s*x(?:\s*,\s*y)?\s*\))\s*=\s*)?(.*)$"#,
            text
        ), let exprRaw = groups.first else { return nil }
        if exprRaw.count > 120 { return nil }
        // If the expression is syntactically complete (e.g. `plot x/0` or `plot 42`)
        // yet strict `parsePlot` rejected it, clear the stale preview immediately.
        if PlotExpression.parse(exprRaw) != nil {
            return nil
        }
        let normalized = exprRaw
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "π", with: "pi")
        let chars = Array(normalized)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch.isWhitespace || ch.isNumber || "+-*/^().,".contains(ch) {
                i += 1
                continue
            }
            if ch.isLetter {
                var ident = ""
                while i < chars.count && (chars[i].isLetter || chars[i].isNumber) {
                    ident.append(chars[i])
                    i += 1
                }
                let lower = ident.lowercased()
                if lower == "x" || lower == "y" || lower == "e" { continue }
                let isLastToken = i == chars.count
                if plotAllowedTokenWords.contains(lower) { continue }
                if isLastToken && plotAllowedTokenWords.contains(where: { $0.hasPrefix(lower) }) { continue }
                return nil
            }
            return nil
        }
        return previous
    }

    private static let colorModifierWords: Set<String> = [
        "but", "and", "a", "bit", "little", "slightly", "much", "very", "really", "way", "far",
        "more", "less",
        "darker", "dark", "deeper", "deep",
        "lighter", "light", "brighter", "paler", "pale",
        "warmer", "warm",
        "cooler", "cool", "colder",
        "vivid", "vibrant", "saturated", "richer", "neon",
        "muted", "soft", "pastel", "desaturated", "dusty"
    ]

    private static let colorAdjectiveWords: Set<String> = [
        "darker", "dark", "deeper", "deep",
        "lighter", "light", "brighter", "paler", "pale",
        "warmer", "warm",
        "cooler", "cool", "colder",
        "vivid", "vibrant", "saturated", "richer", "neon",
        "muted", "soft", "pastel", "desaturated", "dusty"
    ]

    private static func previewColor(_ text: String) -> LiveVisualCard? {
        var working = text.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        var cuePrefix = ""
        if let cueMatch = regexGroups(#"^(?:color|colour|hex|swatch)(?:\s+of|\s*:)?\s+(.+)$"#, working)?.first {
            cuePrefix = "color "
            working = cueMatch.trimmingCharacters(in: .whitespaces)
        }
        func splitBase(_ input: String) -> (base: String, tail: String)? {
            let lower = input.lowercased()
            if let hexMatch = regexGroups(#"^(#[0-9a-fA-F]{6}|#[0-9a-fA-F]{3})(?:[\s,]+(.*))?$"#, input) {
                return (hexMatch[0], hexMatch[1])
            }
            for entry in namedColors {
                if lower == entry.name { return (entry.name, "") }
                if lower.hasPrefix(entry.name) {
                    let after = lower.index(lower.startIndex, offsetBy: entry.name.count)
                    let ch = lower[after]
                    if ch == " " || ch == "," {
                        return (entry.name, String(input[after...]))
                    }
                }
            }
            return nil
        }
        guard let found = splitBase(working) else { return nil }
        let cleanedTail = found.tail.replacingOccurrences(of: ",", with: " ")
        let words = cleanedTail.split(whereSeparator: { $0.isWhitespace }).map { $0.lowercased() }
        var completedAdjectives: [String] = []
        var pendingPrefix: [String] = []
        for (idx, word) in words.enumerated() {
            let isLast = idx == words.count - 1
            if colorModifierWords.contains(word) {
                if colorAdjectiveWords.contains(word) {
                    completedAdjectives.append(contentsOf: pendingPrefix)
                    completedAdjectives.append(word)
                    pendingPrefix.removeAll()
                } else {
                    pendingPrefix.append(word)
                }
            } else if isLast && colorModifierWords.contains(where: { $0.hasPrefix(word) }) {
                // Keep a completed shorter adjective stem (e.g. "darke" keeps "dark")
                // so the swatch never snaps back to the base color mid-word.
                if let stem = colorAdjectiveWords
                    .filter({ word.hasPrefix($0) && $0.count < word.count })
                    .max(by: { $0.count < $1.count }) {
                    completedAdjectives.append(contentsOf: pendingPrefix)
                    completedAdjectives.append(stem)
                    pendingPrefix.removeAll()
                }
                break
            } else {
                return nil
            }
        }
        let candidate = cuePrefix + found.base + (completedAdjectives.isEmpty ? "" : ", " + completedAdjectives.joined(separator: " "))
        return parseColor(candidate)
    }

    private static let distanceExcludedWords: Set<String> = [
        "by", "flight", "drive", "driving", "car", "train", "plane", "time", "long", "cost", "price", "and", "or", "with"
    ]

    private static func previewDistance(_ text: String, previous: LiveVisualCard?) -> LiveVisualCard? {
        guard let previous, case .distance = previous.kind else { return nil }
        let patterns = [
            #"^how\s+far\s+(?:is\s+)?([a-zA-ZÀ-ÿ ,.'’-]{2,40}?)\s+from\s+([a-zA-ZÀ-ÿ ,.'’-]{0,28})$"#,
            #"^how\s+far\s+from\s+([a-zA-ZÀ-ÿ ,.'’-]{2,40}?)\s+to\s+([a-zA-ZÀ-ÿ ,.'’-]{0,28})$"#,
            #"^distance\s+from\s+([a-zA-ZÀ-ÿ ,.'’-]{2,40}?)\s+to\s+([a-zA-ZÀ-ÿ ,.'’-]{0,28})$"#,
            #"^distance\s+between\s+([a-zA-ZÀ-ÿ ,.'’-]{2,40}?)\s+and\s+([a-zA-ZÀ-ÿ ,.'’-]{0,28})$"#,
        ]
        for pattern in patterns {
            if let g = regexGroups(pattern, text), g.count == 2,
               let fromCity = LiveVisualCities.lookup(g[0]) {
                let dest = g[1].trimmingCharacters(in: .whitespaces)
                // Clear stale distance if the destination is already a complete city
                // that failed strict parsing (e.g. "how far is tokyo from tokyo").
                if !dest.isEmpty && LiveVisualCities.lookup(dest) != nil {
                    return nil
                }
                let words = LiveVisualCities.normalize(dest).split(separator: " ").map(String.init)
                guard words.allSatisfy({ !distanceExcludedWords.contains($0) }) else { return nil }
                if dest.isEmpty || LiveVisualCities.hasCityPrefix(dest, excluding: fromCity.name) {
                    return previous
                }
                return nil
            }
        }
        return nil
    }
}
