import Foundation

/// Literal series and ordered steps can go straight into an editable preview.
/// Require the whole input to match. More complex charts go to the model.
struct QuickPage {
    let path: String
    let html: String

    static func parse(_ text: String) -> Self? {
        guard text.utf8.count <= 1024 else { return nil }
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func groups(_ pattern: String, _ input: String) -> [String]? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = regex.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) else { return nil }
            return (1..<match.numberOfRanges).compactMap { i in
                Range(match.range(at: i), in: input).map { String(input[$0]) }
            }
        }
        let start = #"^(?:please )?(?:make|build|create|draw|show)(?: me)? (?:an? )?(?:interactive )?"#
        let head = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>:root{color-scheme:light dark}body{font:17px system-ui;margin:20px auto;padding:0 16px;max-width:640px}h1{font-size:24px}</style>
        """
        let label = #"[\p{L}][\p{L}\p{M}-]{0,30}"#
        let chart = start + #"(?:bar )?chart(?: of (?:my )?([\p{L} -]{1,48}) for| of| for|:)\s+([^!?;]+?)(?:\. (?:let me change [\p{L}-]+ with a slider|add sliders)| with sliders?)?[.]?$"#
        if let parts = groups(chart, query), let body = parts.last {
            let entries = body.replacingOccurrences(of: #",?\s+and\s+"#, with: ",", options: [.regularExpression, .caseInsensitive])
                .components(separatedBy: ",")
            guard (2...32).contains(entries.count) else { return nil }
            var labels = [String](), values = [String]()
            for entry in entries {
                guard let pair = groups(#"^\s*("# + label + #")(?:\s*[:=]\s*|\s+)(-?\d{1,9}(?:\.\d{1,3})?)\s*$"#, entry),
                      pair.count == 2, !labels.contains(pair[0]) else { return nil }
                labels.append(pair[0])
                values.append(pair[1])
            }
            // Only alphabetic labels and decimal numbers can enter markup.
            let title = parts.count == 2 ? parts[0].capitalized : "Bar chart"
            return Self(path: "Chart.html", html: head + """
            <h1>\(title)</h1><p>Move a slider to try a different value.</p>
            <keel-chart labels="\(labels.joined(separator: ","))" values="\(values.joined(separator: ","))"></keel-chart>
            """)
        }
        let flow = start + #"(?:flowchart|diagram)(?: (?:showing |of )[\p{L} -]{1,48})?(?: from |: )(.+?)[.]?$"#
        if let body = groups(flow, query)?.first {
            let words = Set(query.lowercased().split { !$0.isLetter })
            guard words.isDisjoint(with: ["and", "then", "using", "instead", "without", "save", "send", "email", "find", "search", "not"]) else { return nil }
            let steps = body.replacingOccurrences(of: #"\s*(?:→|->|\s+to\s+)\s*"#, with: ",", options: [.regularExpression, .caseInsensitive])
                .components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard (2...20).contains(steps.count), Set(steps).count == steps.count,
                  steps.allSatisfy({ groups("^" + label + "(?: " + label + ")?$", $0) != nil }) else { return nil }
            return Self(path: "Diagram.html", html: head + """
            <h1>Steps</h1><keel-flow steps="\(steps.joined(separator: ","))"></keel-flow>
            """)
        }
        return nil
    }
}
