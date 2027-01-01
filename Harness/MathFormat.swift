import Foundation

/// Pure-Foundation LaTeX math formatter for chat replies.
///
/// Small models routinely emit `\[ ... \]`, `$$ ... $$`, and `\(...\)` even for
/// simple fractions or integrals. Rather than showing raw markup like
/// `\frac{12.5 \times 4}{3 - 3}` or `\int_{0}^{\infty} e^{-x^2} \, dx`, this
/// converts common LaTeX into clean, selectable Unicode math text. Bounded in
/// length and recursion depth so malformed input can never stall the UI.
public enum MathFormat {
    public static let maxInputCharacters = 4_000
    private static let maxDepth = 16

    private static let symbols: [String: String] = [
        // Operators & relations
        "times": "×", "cdot": "·", "div": "÷", "pm": "±", "mp": "∓",
        "neq": "≠", "ne": "≠", "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥",
        "approx": "≈", "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅",
        "propto": "∝", "ll": "≪", "gg": "≫", "subset": "⊂", "supset": "⊃",
        "subseteq": "⊆", "supseteq": "⊇", "in": "∈", "notin": "∉", "ni": "∋",
        "cup": "∪", "cap": "∩", "emptyset": "∅", "varnothing": "∅",
        "land": "∧", "wedge": "∧", "lor": "∨", "vee": "∨", "lnot": "¬", "neg": "¬",
        "forall": "∀", "exists": "∃", "nexists": "∄", "therefore": "∴", "because": "∵",
        "to": "→", "rightarrow": "→", "leftarrow": "←", "leftrightarrow": "↔",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔", "iff": "⇔",
        "mapsto": "↦", "implies": "⇒",
        // Calculus & big operators
        "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
        "sum": "∑", "prod": "∏", "coprod": "∐",
        "partial": "∂", "nabla": "∇", "infty": "∞",
        // Dots & misc
        "ldots": "…", "cdots": "⋯", "vdots": "⋮", "ddots": "⋱", "dots": "…",
        "degree": "°", "circ": "∘", "angle": "∠", "perp": "⊥", "parallel": "∥",
        "prime": "′", "star": "⋆", "ast": "∗", "bullet": "•",
        // Lowercase Greek
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ",
        "epsilon": "ε", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ",
        "pi": "π", "varpi": "ϖ", "rho": "ρ", "varrho": "ϱ",
        "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ",
        "phi": "φ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        // Uppercase Greek
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ",
        "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ",
        "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        // Blackboard bold shortcuts
        "mathbb": "", "mathcal": "", "mathbf": "", "mathrm": "", "mathit": "",
        "mathsf": "", "mathtt": "", "text": "", "textbf": "", "textit": "",
        "textrm": "", "operatorname": "",
    ]

    private static let wrapperCommands: Set<String> = [
        "text", "textbf", "textit", "textrm", "mathrm", "mathbf", "mathit",
        "mathsf", "mathtt", "mathcal", "operatorname", "boxed", "underline", "overline",
    ]

    private static let blackboardBold: [Character: String] = [
        "R": "ℝ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "C": "ℂ", "H": "ℍ", "P": "ℙ", "E": "𝔼",
    ]

    private static let superscripts: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
        "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "−": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
        "a": "ᵃ", "b": "ᵇ", "c": "ᶜ", "d": "ᵈ", "e": "ᵉ", "f": "ᶠ",
        "g": "ᵍ", "h": "ʰ", "i": "ⁱ", "j": "ʲ", "k": "ᵏ", "l": "ˡ",
        "m": "ᵐ", "n": "ⁿ", "o": "ᵒ", "p": "ᵖ", "r": "ʳ", "s": "ˢ",
        "t": "ᵗ", "u": "ᵘ", "v": "ᵛ", "w": "ʷ", "x": "ˣ", "y": "ʸ", "z": "ᶻ",
    ]

    private static let subscripts: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "−": "₋", "=": "₌", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "h": "ₕ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ",
        "l": "ₗ", "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ",
        "s": "ₛ", "t": "ₜ", "u": "ᵤ", "v": "ᵥ", "x": "ₓ",
    ]

    /// Renders a LaTeX math expression (without outer `\[`, `\]`, `$$`, `\(`, `\)`)
    /// into readable Unicode math text.
    public static func render(_ latex: String) -> String {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard trimmed.count <= maxInputCharacters else { return trimmed }
        var parser = Parser(Array(trimmed))
        let rendered = parser.parseSegment(stopAtBrace: false, depth: 0)
        return collapseWhitespace(rendered)
    }

    /// Replaces inline LaTeX math (`\(...\)` and unambiguous `$...$`) with readable
    /// Unicode math while leaving inline code spans and currency amounts untouched.
    public static func renderInline(_ text: String) -> String {
        guard text.contains("\\(") || text.contains("$") else { return text }
        let chars = Array(text)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            // Preserve inline code spans (`...`, ``...``, etc.) verbatim.
            if chars[i] == "`" {
                var run = 0
                while i + run < n && chars[i + run] == "`" { run += 1 }
                var j = i + run
                var closed = false
                while j < n {
                    if chars[j] == "`" {
                        var closeRun = 0
                        while j + closeRun < n && chars[j + closeRun] == "`" { closeRun += 1 }
                        if closeRun == run {
                            out.append(contentsOf: chars[i..<(j + closeRun)])
                            i = j + closeRun
                            closed = true
                            break
                        }
                        j += closeRun
                    } else {
                        j += 1
                    }
                }
                if !closed {
                    out.append(contentsOf: chars[i..<(i + run)])
                    i += run
                }
                continue
            }

            // Inline \( ... \)
            if chars[i] == "\\", i + 1 < n, chars[i + 1] == "(" {
                if let close = findInlineClose(chars, from: i + 2, first: "\\", second: ")") {
                    let inner = String(chars[(i + 2)..<close])
                    let rendered = render(inner)
                    if !rendered.isEmpty {
                        out.append(escapeInlineMarkdown(rendered))
                        i = close + 2
                        continue
                    }
                }
            }

            // Escaped \$ stays literal.
            if chars[i] == "\\", i + 1 < n, chars[i + 1] == "$" {
                out.append(chars[i])
                out.append(chars[i + 1])
                i += 2
                continue
            }

            // Inline $...$ (never $$, never currency like "$43.27 and $129.80").
            if chars[i] == "$", !(i + 1 < n && chars[i + 1] == "$"),
               i + 1 < n, !chars[i + 1].isWhitespace {
                if let close = findDollarClose(chars, from: i + 1) {
                    let inner = String(chars[(i + 1)..<close])
                    if looksLikeInlineLatex(inner) {
                        let rendered = render(inner)
                        if !rendered.isEmpty {
                            out.append(escapeInlineMarkdown(rendered))
                            i = close + 1
                            continue
                        }
                    }
                }
            }

            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func findInlineClose(_ chars: [Character], from start: Int, first: Character, second: Character) -> Int? {
        var j = start
        while j + 1 < chars.count {
            if chars[j] == "\n" { return nil }
            if chars[j] == first && chars[j + 1] == second { return j }
            j += 1
        }
        return nil
    }

    private static func findDollarClose(_ chars: [Character], from start: Int) -> Int? {
        var j = start
        while j < chars.count {
            let c = chars[j]
            if c == "\n" { return nil }
            if c == "\\", j + 1 < chars.count { j += 2; continue }
            if c == "$" {
                if j > start && !chars[j - 1].isWhitespace { return j }
                return nil
            }
            j += 1
        }
        return nil
    }

    /// Strict filter so currency amounts (`$43.27 and $129.80`, `$100`) are never
    /// misidentified as inline LaTeX math.
    private static func looksLikeInlineLatex(_ inner: String) -> Bool {
        guard !inner.isEmpty, inner.count <= 200 else { return false }
        if inner.contains("\\") || inner.contains("^") || inner.contains("_") {
            // Reject accidental currency span like "43.27 ... \n" (newlines already excluded)
            // or "100 and " before a backslash.
            if let first = inner.first, first.isNumber, inner.contains(" ") && !inner.contains("\\") {
                return false
            }
            return true
        }
        return false
    }

    /// Prevents `AttributedString(markdown:)` from interpreting fallback `_` or `*`
    /// in rendered inline math as emphasis.
    private static func escapeInlineMarkdown(_ rendered: String) -> String {
        rendered
            .replacingOccurrences(of: "_", with: "\\_")
            .replacingOccurrences(of: "*", with: "\\*")
    }

    private static func collapseWhitespace(_ text: String) -> String {
        var out = ""
        var prevSpace = false
        for ch in text.trimmingCharacters(in: .whitespacesAndNewlines) {
            if ch == "\n" {
                while out.last == " " { out.removeLast() }
                out.append("\n")
                prevSpace = true
            } else if ch.isWhitespace {
                if !prevSpace { out.append(" "); prevSpace = true }
            } else {
                out.append(ch)
                prevSpace = false
            }
        }
        // Clean up spaces right inside parentheses/brackets: "( a )" -> "(a)"
        return out
            .replacingOccurrences(of: "( ", with: "(")
            .replacingOccurrences(of: " )", with: ")")
            .replacingOccurrences(of: "[ ", with: "[")
            .replacingOccurrences(of: " ]", with: "]")
    }

    private struct Parser {
        let chars: [Character]
        var index = 0

        init(_ chars: [Character]) { self.chars = chars }

        mutating func parseSegment(stopAtBrace: Bool, depth: Int) -> String {
            guard depth <= MathFormat.maxDepth else { return "" }
            var out = ""
            while index < chars.count {
                let c = chars[index]
                if stopAtBrace && c == "}" {
                    index += 1
                    return out
                }
                if c == "{" {
                    index += 1
                    out += parseSegment(stopAtBrace: true, depth: depth + 1)
                    continue
                }
                if c == "^" || c == "_" {
                    index += 1
                    let arg = parseArg(depth: depth + 1)
                    out += formatScript(arg, superscript: c == "^")
                    continue
                }
                if c == "\\" {
                    index += 1
                    out += parseCommand(depth: depth)
                    continue
                }
                if c == "~" {
                    index += 1
                    out += " "
                    continue
                }
                if c == "&" {
                    index += 1
                    out += " "
                    continue
                }
                index += 1
                out.append(c)
            }
            return out
        }

        private mutating func skipSpaces() {
            while index < chars.count && chars[index].isWhitespace { index += 1 }
        }

        private mutating func parseArg(depth: Int) -> String {
            guard depth <= MathFormat.maxDepth else { return "" }
            skipSpaces()
            guard index < chars.count else { return "" }
            if chars[index] == "{" {
                index += 1
                return parseSegment(stopAtBrace: true, depth: depth + 1)
            }
            if chars[index] == "\\" {
                index += 1
                return parseCommand(depth: depth + 1)
            }
            let single = chars[index]
            index += 1
            return String(single)
        }

        private mutating func parseCommand(depth: Int) -> String {
            guard index < chars.count else { return "" }
            let next = chars[index]
            // Control symbol (non-letter): \, \; \: \! \\ \{ \} \% \$ \& \_ \ (space)
            if !next.isLetter {
                index += 1
                switch next {
                case ",", ";", ":", " ": return " "
                case "!": return ""
                case "\\": return "\n"
                case "{", "}", "%", "$", "&", "_", "#": return String(next)
                case "|": return "‖"
                default: return String(next)
                }
            }
            var name = ""
            while index < chars.count && chars[index].isLetter {
                name.append(chars[index])
                index += 1
            }
            // Sizing/delimiter prefixes: \left, \right, \big, \Big, \bigg, \Bigg
            if ["left", "right", "middle", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr"].contains(name) {
                skipSpaces()
                if index < chars.count && chars[index] == "." {
                    index += 1 // invisible delimiter `\left.` / `\right.`
                }
                return ""
            }
            if ["quad", "qquad", "enspace", "thinspace", "space"].contains(name) {
                return " "
            }
            if ["displaystyle", "textstyle", "scriptstyle", "limits", "nolimits"].contains(name) {
                return ""
            }
            if name == "frac" || name == "dfrac" || name == "tfrac" {
                let num = collapseWhitespace(parseArg(depth: depth + 1))
                let den = collapseWhitespace(parseArg(depth: depth + 1))
                return "\(parenthesizeIfCompound(num)) / \(parenthesizeIfCompound(den))"
            }
            if name == "sqrt" {
                skipSpaces()
                var rootIndex: String?
                if index < chars.count && chars[index] == "[" {
                    index += 1
                    var idxChars = ""
                    while index < chars.count && chars[index] != "]" {
                        idxChars.append(chars[index]); index += 1
                    }
                    if index < chars.count { index += 1 }
                    rootIndex = collapseWhitespace(idxChars)
                }
                let body = collapseWhitespace(parseArg(depth: depth + 1))
                let prefix = rootIndex.map { formatScript($0, superscript: true) } ?? ""
                return "\(prefix)√\(needsParensAfterRoot(body) ? "(\(body))" : body)"
            }
            if name == "mathbb" {
                let inner = collapseWhitespace(parseArg(depth: depth + 1))
                if inner.count == 1, let first = inner.first, let mapped = blackboardBold[first] {
                    return mapped
                }
                return inner
            }
            if wrapperCommands.contains(name) {
                return parseArg(depth: depth + 1)
            }
            if let symbol = symbols[name] {
                return symbol
            }
            // Known math functions keep their plain name (\sin, \cos, \ln, \log, \lim, \exp, etc.)
            return name
        }

        private func parenthesizeIfCompound(_ text: String) -> String {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return "" }
            if trimmed.hasPrefix("(") && trimmed.hasSuffix(")") && isBalancedParens(trimmed) {
                return trimmed
            }
            let hasBinaryOp = trimmed.dropFirst().contains(where: { "+-−×÷/=".contains($0) }) || trimmed.contains(" ")
            return hasBinaryOp ? "(\(trimmed))" : trimmed
        }

        private func isBalancedParens(_ text: String) -> Bool {
            var depth = 0
            for (i, ch) in text.enumerated() {
                if ch == "(" { depth += 1 }
                else if ch == ")" {
                    depth -= 1
                    if depth == 0 && i < text.count - 1 { return false }
                }
            }
            return depth == 0
        }

        private func needsParensAfterRoot(_ text: String) -> Bool {
            guard text.count > 1 else { return false }
            if text.allSatisfy({ $0.isNumber || $0 == "." }) { return false }
            return true
        }

        private func formatScript(_ raw: String, superscript: Bool) -> String {
            let text = collapseWhitespace(raw)
            guard !text.isEmpty else { return "" }
            let table = superscript ? MathFormat.superscripts : MathFormat.subscripts
            if text.allSatisfy({ table[$0] != nil }) {
                return String(text.compactMap { table[$0] })
            }
            let marker = superscript ? "^" : "_"
            return text.count == 1 ? "\(marker)\(text)" : "\(marker)(\(text))"
        }
    }
}
