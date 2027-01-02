import Foundation

/// Instant offline calculator and unit converter for both Chat and Work modes.
/// Pure Foundation Swift (no WKWebView, no network, no permissions), bounded in
/// input length, token count, and recursion depth.
public enum CalculateTool {
    public static let name = "calculate"
    public static let maxExpressionCharacters = 256
    public static let maxTokens = 256
    public static let maxDepth = 32

    public static let tool = #"{"type":"function","function":{"name":"calculate","description":"Evaluate a math expression (+, -, *, /, ^, %, parentheses, sqrt, abs, round, sin, cos, tan, ln, log10, pi, e) or convert units (length, weight, temperature, volume, area, speed, time, data). Offline. Uses floating point except for direct integer products up to 18 digits per operand.","parameters":{"type":"object","properties":{"expression":{"type":"string"},"value":{"type":"number"},"from":{"type":"string"},"to":{"type":"string"}},"required":[]}}}"#

    public enum Problem: LocalizedError, Equatable {
        case badArguments
        case emptyInput
        case tooLong
        case syntax(String)
        case divisionByZero
        case mathDomain
        case unknownUnit(String)
        case incompatibleUnits(String, String)

        public var errorDescription: String? {
            switch self {
            case .badArguments:
                return "Invalid tool call: pass expression, or value with from and to units."
            case .emptyInput:
                return "Expected a math expression or a unit conversion (value, from, to)."
            case .tooLong:
                return "Expression is at most \(CalculateTool.maxExpressionCharacters) characters."
            case .syntax(let detail):
                return "Could not parse expression: \(detail)"
            case .divisionByZero:
                return "Cannot divide by zero."
            case .mathDomain:
                return "Math result is undefined or out of range."
            case .unknownUnit(let unit):
                return "Unknown unit '\(unit)'. Supported: mm, cm, m, km, in, ft, yd, mi, mg, g, kg, oz, lb, C, F, K, ml, l, tsp, tbsp, cup, fl oz, pt, qt, gal, m2, km2, ft2, acre, ha, m/s, km/h, mph, kn, ms, s, min, h, d, wk, B, KB, MB, GB, TB."
            case .incompatibleUnits(let from, let to):
                return "Cannot convert between '\(from)' and '\(to)' (different unit categories)."
            }
        }
    }

    /// Offered in Chat mode when the user's message involves math or unit conversion,
    /// so plain writing chats keep the short prompt.
    public static func isMentioned(in message: String) -> Bool {
        let lower = message.lowercased()
        let cues = [
            "calculate", "compute", "convert", "how many ", "how much is",
            "percent", "%", "sqrt", "square root",
            "celsius", "fahrenheit", "kelvin",
            "miles", "kilometers", "kilometres", "km ", "mph", "km/h",
            "pounds", "lbs", "kilograms", "kg ", "ounces", "grams",
            "inches", "feet", "meters", "metres", "centimeters",
            "liters", "litres", "gallons", "cups", "tablespoons", "teaspoons",
            "acres", "hectares", "gigabytes", "megabytes", "terabytes",
            " + ", " - ", " * ", " / ", " ^ ", " × ", " ÷ "
        ]
        if cues.contains(where: { lower.contains($0) }) { return true }
        // Match explicit arithmetic between numbers like "18*24" or "100/7"
        let hasDigitOpDigit = lower.range(of: #"\d\s*[\+\-\*/\^×÷]\s*\d"#, options: .regularExpression) != nil
        return hasDigitOpDigit
    }

    public static func execute(_ arguments: [String: String]) throws -> String {
        guard Set(arguments.keys).isSubset(of: ["expression", "value", "from", "to"]) else {
            throw Problem.badArguments
        }
        let expr = (arguments["expression"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawValue = (arguments["value"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let fromUnit = (arguments["from"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let toUnit = (arguments["to"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if !fromUnit.isEmpty || !toUnit.isEmpty {
            guard !fromUnit.isEmpty, !toUnit.isEmpty else { throw Problem.badArguments }
            let inputNumber: Double
            if !rawValue.isEmpty {
                guard let parsed = Double(rawValue.replacingOccurrences(of: ",", with: "")), parsed.isFinite else {
                    throw Problem.syntax("invalid number '\(rawValue)'")
                }
                inputNumber = parsed
            } else if !expr.isEmpty {
                inputNumber = try evaluate(expr)
            } else {
                throw Problem.emptyInput
            }
            let (converted, fromLabel, toLabel) = try convert(inputNumber, from: fromUnit, to: toUnit)
            return "\(formatNumber(inputNumber)) \(fromLabel) = \(formatNumber(converted)) \(toLabel)"
        }

        guard !expr.isEmpty else { throw Problem.emptyInput }
        if let product = QuickArithmetic.integerProduct(expr) { return "\(expr) = \(product)" }
        let result = try evaluate(expr)
        return "\(expr) = \(formatNumber(result))"
    }

    // MARK: - Math Evaluator

    public static func evaluate(_ expression: String) throws -> Double {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Problem.emptyInput }
        guard trimmed.count <= maxExpressionCharacters else { throw Problem.tooLong }
        let tokens = try tokenize(trimmed)
        guard !tokens.isEmpty else { throw Problem.emptyInput }
        var parser = Parser(tokens: tokens)
        let value = try parser.parseExpression(depth: 0)
        guard parser.isAtEnd else {
            throw Problem.syntax("unexpected trailing token")
        }
        guard value.isFinite else { throw Problem.mathDomain }
        return value
    }

    private enum Token: Equatable {
        case number(Double)
        case ident(String)
        case plus, minus, star, slash, caret, percent
        case lparen, rparen, comma
    }

    private static func tokenize(_ input: String) throws -> [Token] {
        // Normalize common Unicode math symbols and "15% of 200" phrasing.
        let normalized = input
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "π", with: "pi")
        let chars = Array(normalized)
        var tokens: [Token] = []
        /// Tracks whether each open parenthesis belongs to a function call (`true`) or grouping (`false`).
        var parenIsCall: [Bool] = []
        var i = 0
        while i < chars.count {
            if tokens.count >= maxTokens { throw Problem.tooLong }
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            if c.isNumber || (c == "." && i + 1 < chars.count && chars[i + 1].isNumber) {
                let inCallArgs = parenIsCall.last == true
                var numStr = ""
                var hasDot = false
                while i < chars.count {
                    let ch = chars[i]
                    if ch.isNumber {
                        numStr.append(ch); i += 1
                    } else if ch == "." && !hasDot {
                        hasDot = true; numStr.append(ch); i += 1
                    } else if ch == "," && !hasDot && !inCallArgs
                        && i + 3 < chars.count && chars[i + 1].isNumber && chars[i + 2].isNumber && chars[i + 3].isNumber
                        && (i + 4 == chars.count || !chars[i + 4].isNumber) {
                        // Thousands separator like 1,000 (never inside function call argument lists)
                        i += 1
                    } else if (ch == "e" || ch == "E") && i + 1 < chars.count {
                        let next = chars[i + 1]
                        if next.isNumber || ((next == "+" || next == "-") && i + 2 < chars.count && chars[i + 2].isNumber) {
                            numStr.append(ch); i += 1
                            if chars[i] == "+" || chars[i] == "-" { numStr.append(chars[i]); i += 1 }
                        } else {
                            break
                        }
                    } else {
                        break
                    }
                }
                guard let value = Double(numStr), value.isFinite else {
                    throw Problem.syntax("invalid number '\(numStr)'")
                }
                tokens.append(.number(value))
                continue
            }
            if c.isLetter || c == "_" {
                var ident = ""
                while i < chars.count && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_") {
                    ident.append(chars[i]); i += 1
                }
                let lower = ident.lowercased()
                if lower == "of" {
                    tokens.append(.star)
                } else {
                    tokens.append(.ident(lower))
                }
                continue
            }
            switch c {
            case "+": tokens.append(.plus)
            case "-": tokens.append(.minus)
            case "*": tokens.append(.star)
            case "/": tokens.append(.slash)
            case "^": tokens.append(.caret)
            case "%": tokens.append(.percent)
            case "(":
                let isCall: Bool
                if case .ident(let name) = tokens.last, name != "pi" && name != "e" {
                    isCall = true
                } else {
                    isCall = false
                }
                parenIsCall.append(isCall)
                tokens.append(.lparen)
            case ")":
                if !parenIsCall.isEmpty { parenIsCall.removeLast() }
                tokens.append(.rparen)
            case ",": tokens.append(.comma)
            default: throw Problem.syntax("unexpected character '\(c)'")
            }
            i += 1
        }
        return tokens
    }

    private struct Parser {
        let tokens: [Token]
        var index = 0
        var isAtEnd: Bool { index >= tokens.count }
        var current: Token? { index < tokens.count ? tokens[index] : nil }

        mutating func parseExpression(depth: Int) throws -> Double {
            guard depth <= CalculateTool.maxDepth else { throw Problem.syntax("expression nested too deeply") }
            let leftStart = index
            var left = try parseTerm(depth: depth)
            var leftWasPercent = index > leftStart && tokens[index - 1] == .percent
            while let tok = current, tok == .plus || tok == .minus {
                index += 1
                let startIndex = index
                let right = try parseTerm(depth: depth)
                // Natural percentage add/subtract: "100 + 25.5%" -> 125.5, "80 - 20%" -> 64.
                // Only triggers when the left side isn't itself a percentage ("50% + 25%" -> 0.75)
                // and the right-hand term is a plain percentage (no `*`, `/`, or `^`).
                let isDirectPercent = !leftWasPercent
                    && index > startIndex
                    && tokens[index - 1] == .percent
                    && !tokens[startIndex..<index].contains(where: { $0 == .star || $0 == .slash || $0 == .caret })
                if isDirectPercent {
                    left = tok == .plus ? left * (1.0 + right) : left * (1.0 - right)
                } else {
                    left = tok == .plus ? left + right : left - right
                }
                leftWasPercent = false
            }
            return left
        }

        mutating func parseTerm(depth: Int) throws -> Double {
            var left = try parseUnary(depth: depth)
            while let tok = current {
                if tok == .star || tok == .slash {
                    index += 1
                    let right = try parseUnary(depth: depth)
                    if tok == .slash {
                        guard right != 0 else { throw Problem.divisionByZero }
                        left /= right
                    } else {
                        left *= right
                    }
                } else if case .lparen = tok {
                    // Implicit multiplication: 2(3+4)
                    let right = try parseUnary(depth: depth)
                    left *= right
                } else if case .ident = tok {
                    // Implicit multiplication: 2pi
                    let right = try parseUnary(depth: depth)
                    left *= right
                } else {
                    break
                }
            }
            return left
        }

        mutating func parseUnary(depth: Int) throws -> Double {
            guard depth <= CalculateTool.maxDepth else { throw Problem.syntax("expression nested too deeply") }
            if current == .minus {
                index += 1
                return -(try parseUnary(depth: depth + 1))
            }
            if current == .plus {
                index += 1
                return try parseUnary(depth: depth + 1)
            }
            return try parsePower(depth: depth)
        }

        mutating func parsePower(depth: Int) throws -> Double {
            guard depth <= CalculateTool.maxDepth else { throw Problem.syntax("expression nested too deeply") }
            let base = try parsePostfix(depth: depth)
            if current == .caret {
                index += 1
                let exp = try parseUnary(depth: depth + 1)
                let result = pow(base, exp)
                guard result.isFinite else { throw Problem.mathDomain }
                return result
            }
            return base
        }

        mutating func parsePostfix(depth: Int) throws -> Double {
            var value = try parsePrimary(depth: depth)
            while current == .percent {
                index += 1
                value /= 100.0
            }
            return value
        }

        mutating func parsePrimary(depth: Int) throws -> Double {
            guard depth <= CalculateTool.maxDepth else { throw Problem.syntax("expression nested too deeply") }
            guard let tok = current else { throw Problem.syntax("unexpected end of expression") }
            switch tok {
            case .number(let val):
                index += 1
                return val
            case .lparen:
                index += 1
                let val = try parseExpression(depth: depth + 1)
                guard current == .rparen else { throw Problem.syntax("missing ')'") }
                index += 1
                return val
            case .ident(let name):
                index += 1
                if name == "pi" { return Double.pi }
                if name == "e" { return M_E }
                guard current == .lparen else {
                    throw Problem.syntax("unknown identifier '\(name)'")
                }
                index += 1
                var args: [Double] = []
                if current != .rparen {
                    args.append(try parseExpression(depth: depth + 1))
                    while current == .comma {
                        index += 1
                        args.append(try parseExpression(depth: depth + 1))
                    }
                }
                guard current == .rparen else { throw Problem.syntax("missing ')' after \(name)") }
                index += 1
                return try applyFunction(name, args: args)
            default:
                throw Problem.syntax("unexpected token")
            }
        }

        private func applyFunction(_ name: String, args: [Double]) throws -> Double {
            func one() throws -> Double {
                guard args.count == 1 else { throw Problem.syntax("\(name) expects 1 argument") }
                return args[0]
            }
            func two() throws -> (Double, Double) {
                guard args.count == 2 else { throw Problem.syntax("\(name) expects 2 arguments") }
                return (args[0], args[1])
            }
            let result: Double
            switch name {
            case "sqrt":
                let x = try one(); guard x >= 0 else { throw Problem.mathDomain }; result = sqrt(x)
            case "abs": result = abs(try one())
            case "round": result = (try one()).rounded()
            case "floor": result = floor(try one())
            case "ceil": result = ceil(try one())
            case "sin": result = sin(try one())
            case "cos": result = cos(try one())
            case "tan": result = tan(try one())
            case "asin": result = asin(try one())
            case "acos": result = acos(try one())
            case "atan": result = atan(try one())
            case "ln":
                let x = try one(); guard x > 0 else { throw Problem.mathDomain }; result = log(x)
            case "log", "log10":
                let x = try one(); guard x > 0 else { throw Problem.mathDomain }; result = log10(x)
            case "log2":
                let x = try one(); guard x > 0 else { throw Problem.mathDomain }; result = log2(x)
            case "exp": result = exp(try one())
            case "pow":
                let (a, b) = try two(); result = pow(a, b)
            case "min":
                guard !args.isEmpty else { throw Problem.syntax("min expects arguments") }
                result = args.min()!
            case "max":
                guard !args.isEmpty else { throw Problem.syntax("max expects arguments") }
                result = args.max()!
            default:
                throw Problem.syntax("unknown function '\(name)'")
            }
            guard result.isFinite else { throw Problem.mathDomain }
            return result
        }
    }

    // MARK: - Unit Conversion

    private enum Dimension {
        case length, mass, temperature, volume, area, speed, time, data
    }

    private struct UnitSpec {
        let dimension: Dimension
        let label: String
        /// Factor to convert to the dimension's base unit (ignored for temperature).
        let toBase: Double
    }

    public static func convert(_ value: Double, from rawFrom: String, to rawTo: String) throws -> (value: Double, fromLabel: String, toLabel: String) {
        guard let from = resolveUnit(rawFrom) else { throw Problem.unknownUnit(rawFrom) }
        guard let to = resolveUnit(rawTo) else { throw Problem.unknownUnit(rawTo) }
        guard from.dimension == to.dimension else {
            throw Problem.incompatibleUnits(rawFrom, rawTo)
        }
        let converted: Double
        if from.dimension == .temperature {
            converted = convertTemperature(value, from: from.label, to: to.label)
        } else {
            converted = (value * from.toBase) / to.toBase
        }
        guard converted.isFinite else { throw Problem.mathDomain }
        return (converted, from.label, to.label)
    }

    private static func convertTemperature(_ value: Double, from: String, to: String) -> Double {
        let celsius: Double
        switch from {
        case "°C": celsius = value
        case "°F": celsius = (value - 32.0) * 5.0 / 9.0
        case "K": celsius = value - 273.15
        default: celsius = value
        }
        switch to {
        case "°C": return celsius
        case "°F": return celsius * 9.0 / 5.0 + 32.0
        case "K": return celsius + 273.15
        default: return celsius
        }
    }

    private static func resolveUnit(_ raw: String) -> UnitSpec? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "°", with: "")
            .replacingOccurrences(of: "²", with: "2")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        switch key {
        // Length (base: meter)
        case "mm", "millimeter", "millimeters", "millimetre", "millimetres": return UnitSpec(dimension: .length, label: "mm", toBase: 0.001)
        case "cm", "centimeter", "centimeters", "centimetre", "centimetres": return UnitSpec(dimension: .length, label: "cm", toBase: 0.01)
        case "m", "meter", "meters", "metre", "metres": return UnitSpec(dimension: .length, label: "m", toBase: 1.0)
        case "km", "kilometer", "kilometers", "kilometre", "kilometres": return UnitSpec(dimension: .length, label: "km", toBase: 1000.0)
        case "in", "inch", "inches": return UnitSpec(dimension: .length, label: "in", toBase: 0.0254)
        case "ft", "foot", "feet": return UnitSpec(dimension: .length, label: "ft", toBase: 0.3048)
        case "yd", "yard", "yards": return UnitSpec(dimension: .length, label: "yd", toBase: 0.9144)
        case "mi", "mile", "miles": return UnitSpec(dimension: .length, label: "mi", toBase: 1609.344)
        case "nmi", "nautical mile", "nautical miles": return UnitSpec(dimension: .length, label: "nmi", toBase: 1852.0)

        // Mass (base: kilogram)
        case "mg", "milligram", "milligrams": return UnitSpec(dimension: .mass, label: "mg", toBase: 1e-6)
        case "g", "gram", "grams": return UnitSpec(dimension: .mass, label: "g", toBase: 0.001)
        case "kg", "kilogram", "kilograms": return UnitSpec(dimension: .mass, label: "kg", toBase: 1.0)
        case "t", "tonne", "tonnes", "metric ton", "metric tons": return UnitSpec(dimension: .mass, label: "t", toBase: 1000.0)
        case "oz", "ounce", "ounces": return UnitSpec(dimension: .mass, label: "oz", toBase: 0.028349523125)
        case "lb", "lbs", "pound", "pounds": return UnitSpec(dimension: .mass, label: "lb", toBase: 0.45359237)
        case "st", "stone", "stones": return UnitSpec(dimension: .mass, label: "st", toBase: 6.35029318)

        // Temperature
        case "c", "celsius", "centigrade": return UnitSpec(dimension: .temperature, label: "°C", toBase: 1)
        case "f", "fahrenheit": return UnitSpec(dimension: .temperature, label: "°F", toBase: 1)
        case "k", "kelvin": return UnitSpec(dimension: .temperature, label: "K", toBase: 1)

        // Volume (base: liter)
        case "ml", "milliliter", "milliliters", "millilitre", "millilitres": return UnitSpec(dimension: .volume, label: "mL", toBase: 0.001)
        case "cl", "centiliter", "centiliters": return UnitSpec(dimension: .volume, label: "cL", toBase: 0.01)
        case "dl", "deciliter", "deciliters": return UnitSpec(dimension: .volume, label: "dL", toBase: 0.1)
        case "l", "liter", "liters", "litre", "litres": return UnitSpec(dimension: .volume, label: "L", toBase: 1.0)
        case "tsp", "teaspoon", "teaspoons": return UnitSpec(dimension: .volume, label: "tsp", toBase: 0.00492892159375)
        case "tbsp", "tablespoon", "tablespoons": return UnitSpec(dimension: .volume, label: "tbsp", toBase: 0.01478676478125)
        case "fl oz", "floz", "fluid ounce", "fluid ounces": return UnitSpec(dimension: .volume, label: "fl oz", toBase: 0.0295735295625)
        case "cup", "cups": return UnitSpec(dimension: .volume, label: "cup", toBase: 0.2365882365)
        case "pt", "pint", "pints": return UnitSpec(dimension: .volume, label: "pt", toBase: 0.473176473)
        case "qt", "quart", "quarts": return UnitSpec(dimension: .volume, label: "qt", toBase: 0.946352946)
        case "gal", "gallon", "gallons": return UnitSpec(dimension: .volume, label: "gal", toBase: 3.785411784)

        // Area (base: square meter)
        case "mm2", "sq mm": return UnitSpec(dimension: .area, label: "mm²", toBase: 1e-6)
        case "cm2", "sq cm": return UnitSpec(dimension: .area, label: "cm²", toBase: 1e-4)
        case "m2", "sq m", "sqm", "square meter", "square meters", "square metre", "square metres": return UnitSpec(dimension: .area, label: "m²", toBase: 1.0)
        case "km2", "sq km", "square kilometer", "square kilometers": return UnitSpec(dimension: .area, label: "km²", toBase: 1e6)
        case "ha", "hectare", "hectares": return UnitSpec(dimension: .area, label: "ha", toBase: 10_000.0)
        case "in2", "sq in", "square inch", "square inches": return UnitSpec(dimension: .area, label: "in²", toBase: 0.00064516)
        case "ft2", "sq ft", "sqft", "square foot", "square feet": return UnitSpec(dimension: .area, label: "ft²", toBase: 0.09290304)
        case "yd2", "sq yd": return UnitSpec(dimension: .area, label: "yd²", toBase: 0.83612736)
        case "acre", "acres": return UnitSpec(dimension: .area, label: "acre", toBase: 4046.8564224)
        case "mi2", "sq mi", "square mile", "square miles": return UnitSpec(dimension: .area, label: "mi²", toBase: 2_589_988.110336)

        // Speed (base: m/s)
        case "m/s", "mps": return UnitSpec(dimension: .speed, label: "m/s", toBase: 1.0)
        case "km/h", "kph", "kmh": return UnitSpec(dimension: .speed, label: "km/h", toBase: 1.0 / 3.6)
        case "mph": return UnitSpec(dimension: .speed, label: "mph", toBase: 0.44704)
        case "kn", "kt", "knot", "knots": return UnitSpec(dimension: .speed, label: "kn", toBase: 1852.0 / 3600.0)

        // Time (base: second)
        case "ms", "millisecond", "milliseconds": return UnitSpec(dimension: .time, label: "ms", toBase: 0.001)
        case "s", "sec", "second", "seconds": return UnitSpec(dimension: .time, label: "s", toBase: 1.0)
        case "min", "minute", "minutes": return UnitSpec(dimension: .time, label: "min", toBase: 60.0)
        case "h", "hr", "hour", "hours": return UnitSpec(dimension: .time, label: "h", toBase: 3600.0)
        case "d", "day", "days": return UnitSpec(dimension: .time, label: "d", toBase: 86_400.0)
        case "wk", "week", "weeks": return UnitSpec(dimension: .time, label: "wk", toBase: 604_800.0)
        case "yr", "year", "years": return UnitSpec(dimension: .time, label: "yr", toBase: 31_557_600.0)

        // Data (base: byte; decimal SI + binary IEC)
        case "b", "byte", "bytes": return UnitSpec(dimension: .data, label: "B", toBase: 1.0)
        case "kb", "kilobyte", "kilobytes": return UnitSpec(dimension: .data, label: "KB", toBase: 1e3)
        case "mb", "megabyte", "megabytes": return UnitSpec(dimension: .data, label: "MB", toBase: 1e6)
        case "gb", "gigabyte", "gigabytes": return UnitSpec(dimension: .data, label: "GB", toBase: 1e9)
        case "tb", "terabyte", "terabytes": return UnitSpec(dimension: .data, label: "TB", toBase: 1e12)
        case "kib": return UnitSpec(dimension: .data, label: "KiB", toBase: 1024.0)
        case "mib": return UnitSpec(dimension: .data, label: "MiB", toBase: 1_048_576.0)
        case "gib": return UnitSpec(dimension: .data, label: "GiB", toBase: 1_073_741_824.0)
        case "tib": return UnitSpec(dimension: .data, label: "TiB", toBase: 1_099_511_627_776.0)

        default: return nil
        }
    }

    static func formatNumber(_ value: Double) -> String {
        if value == 0 { return "0" }
        let roundedInt = value.rounded()
        if roundedInt != 0 && abs(value - roundedInt) < 1e-11 && abs(value) < 1e15 {
            return String(Int64(roundedInt))
        }
        // Clean floating-point representation to 10 significant digits.
        let formatted = String(format: "%.10g", locale: Locale(identifier: "en_US_POSIX"), value)
        return formatted
    }
}
