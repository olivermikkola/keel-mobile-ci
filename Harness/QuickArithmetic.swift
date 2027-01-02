import Foundation

/// Answers a whole, single-operation request without asking the language model.
enum QuickArithmetic {
    private static let expression = try! NSRegularExpression(
        pattern: #"(?i)\A\s*¿?\s*(?:(?:what is|what['’]s|how much is|calculate|compute|paljonko on|mitä on|laske|cuánto es|cuanto es|calcula|was ist|wie viel ist|berechne|combien font|combien fait|calcule)\s+)?([+-]?[0-9]{1,9}(?:\.[0-9]{1,6})?)\s*(\+|-|−|\*|×|x|/|÷|plus|minus|times|multiplied by|divided by)\s*([+-]?[0-9]{1,9}(?:\.[0-9]{1,6})?)\s*[?!.=]?(?:\s+reply with (?:just |only )?the number[.!]?)?\s*\z"#
    )

    /// Rejects date and phone-number shapes shared by both instant arithmetic routes.
    public static func isAmbiguousNonMath(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        // Keep `=` because it signals explicit math intent; strip trailing `?`, `!`, `.`, `,`, `;`.
        var body = trimmed
        while let last = body.last, "?!.,;".contains(last) {
            body.removeLast()
        }
        body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerWhole = trimmed.lowercased()
        let hasCalculateCue = lowerWhole.hasPrefix("calculate ") || lowerWhole.hasPrefix("compute ")
        let questionPrefixes = ["what is ", "what's ", "what’s ", "how much is "]
        let hasQuestionCue = questionPrefixes.contains { lowerWhole.hasPrefix($0) }
        let hasExplicitMathCue = hasCalculateCue || hasQuestionCue || trimmed.contains("=")

        func matches(_ pattern: String, _ value: String) -> Bool {
            value.range(of: pattern, options: .regularExpression) != nil
        }

        if !hasCalculateCue && !trimmed.contains("=") {
            var dateBody = body
            let lowerBody = body.lowercased()
            if let prefix = questionPrefixes.first(where: { lowerBody.hasPrefix($0) }) {
                dateBody = String(body.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if looksLikeDate(dateBody) {
                return true
            }
        }
        if !hasExplicitMathCue {
            if matches(#"^\+\d[\d\s-]{4,}$"#, body)
                || matches(#"^\d{3}-\d{4}$"#, body)
                || matches(#"^\+?\d{1,4}(?:-\d{2,4}){2,}$"#, body) {
                return true
            }
        }
        return false
    }

    private static func looksLikeDate(_ value: String) -> Bool {
        func isASCIIDigits(_ s: Substring) -> Bool {
            !s.isEmpty && s.allSatisfy { $0 >= "0" && $0 <= "9" }
        }

        // YYYY-MM
        let ymParts = value.split(separator: "-", omittingEmptySubsequences: false)
        if ymParts.count == 2,
           ymParts[0].count == 4, ymParts[1].count == 2,
           isASCIIDigits(ymParts[0]), isASCIIDigits(ymParts[1]),
           let year = Int(ymParts[0]), (1900...2100).contains(year),
           let month = Int(ymParts[1]), (1...12).contains(month) {
            return true
        }

        // Three-part dates require identical separators and plausible components.
        for sep in ["-", "/", "."] as [Character] {
            let parts = value.split(separator: sep, omittingEmptySubsequences: false)
            guard parts.count == 3, parts.allSatisfy(isASCIIDigits) else { continue }
            guard let p0 = Int(parts[0]), let p1 = Int(parts[1]), let p2 = Int(parts[2]) else { continue }

            // YYYY-MM-DD or YYYY/MM/DD
            if sep != ".",
               parts[0].count == 4, (1...2).contains(parts[1].count), (1...2).contains(parts[2].count),
               (1000...2999).contains(p0), (1...12).contains(p1), (1...31).contains(p2) {
                return true
            }

            // D-M-YYYY, M-D-YYYY, D/M/YYYY, M/D/YYYY, D.M.YYYY, M.D.YYYY (and 2-digit year)
            if (1...2).contains(parts[0].count), (1...2).contains(parts[1].count),
               (parts[2].count == 2 || parts[2].count == 4) {
                let yearValid = parts[2].count == 2 || (1000...2999).contains(p2)
                let mdValid = ((1...12).contains(p0) && (1...31).contains(p1))
                    || ((1...31).contains(p0) && (1...12).contains(p1))
                if yearValid && mdValid {
                    return true
                }
            }
        }
        return false
    }

    // Two 18-digit integers need at most 36 significant digits. Decimal
    // represents that product exactly without a round trip through Double.
    static func integerProduct(_ text: String) -> String? {
        guard text.utf8.count <= 100,
              text.range(of: #"^\s*[+-]?[0-9]{1,18}\s*[*×xX]\s*[+-]?[0-9]{1,18}\s*$"#,
                         options: .regularExpression) != nil else { return nil }
        let parts = text.split(whereSeparator: { "*×xX".contains($0) })
        let locale = Locale(identifier: "en_US_POSIX")
        guard parts.count == 2,
              let a = Decimal(string: parts[0].trimmingCharacters(in: .whitespacesAndNewlines), locale: locale),
              let b = Decimal(string: parts[1].trimmingCharacters(in: .whitespacesAndNewlines), locale: locale)
        else { return nil }
        return canonical(a * b)
    }

    private static let wrappedIntegerProduct = try! NSRegularExpression(
        pattern: #"(?i)\A\s*¿?\s*(?:(?:what is|what['’]s|how much is|calculate|compute)\s+)?([+-]?[0-9]{1,18})\s*(\*|×|x|times|multiplied by)\s*([+-]?[0-9]{1,18})\s*[?!.=]?(?:\s+reply with (?:just |only )?the number[.!]?)?\s*\z"#
    )

    static func answer(_ text: String) -> String? {
        guard !isAmbiguousNonMath(text) else { return nil }
        if let product = integerProduct(text) { return product }
        if text.utf8.count <= 180,
           let match = wrappedIntegerProduct.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let leftRange = Range(match.range(at: 1), in: text),
           let rightRange = Range(match.range(at: 3), in: text) {
            let locale = Locale(identifier: "en_US_POSIX")
            if let a = Decimal(string: String(text[leftRange]), locale: locale),
               let b = Decimal(string: String(text[rightRange]), locale: locale) {
                return canonical(a * b)
            }
        }
        if text.utf8.count <= 180, text.contains("(") {
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.range(of: #"^[0-9.()+*/×÷− \-]+[?!.=]?$"#, options: .regularExpression) != nil {
                let expr = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "?!.="))
                do { _ = try CalculateTool.evaluate(expr) }
                catch CalculateTool.Problem.divisionByZero { return "Cannot divide by zero." }
                catch { return nil }
            }
        }
        guard text.utf8.count <= 180,
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let leftRange = Range(match.range(at: 1), in: text),
              let operatorRange = Range(match.range(at: 2), in: text),
              let rightRange = Range(match.range(at: 3), in: text) else { return nil }
        let locale = Locale(identifier: "en_US_POSIX")
        guard let left = Decimal(string: String(text[leftRange]), locale: locale),
              let right = Decimal(string: String(text[rightRange]), locale: locale) else { return nil }

        switch text[operatorRange].lowercased() {
        case "+", "plus": return canonical(left + right)
        case "-", "−", "minus": return canonical(left - right)
        case "*", "×", "x", "times", "multiplied by": return canonical(left * right)
        case "/", "÷", "divided by":
            guard right != 0 else { return "Cannot divide by zero." }
            var result = left / right
            var rounded = Decimal()
            NSDecimalRound(&rounded, &result, 10, .plain)
            // Check the reverse operation since division of a recurring decimal
            // can lose precision before it reaches the explicit rounding step.
            return rounded * right == left ? canonical(rounded) : "≈ " + canonical(rounded)
        default: return nil
        }
    }

    private static func canonical(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }
}
