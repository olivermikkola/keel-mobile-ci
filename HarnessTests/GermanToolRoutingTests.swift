import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

/// The same check as `FinnishToolRoutingTests`, with everyday German requests.
final class GermanToolRoutingTests: XCTestCase {
    static let requests: [(String, String)] = [
        ("Wie wird das Wetter morgen in Köln, regnet es?", "weather"),
        ("Brauche ich heute Nachmittag einen Regenschirm?", "weather"),
        ("Ist es kalt in München?", "weather"),
        ("Erinnere mich am Freitag daran, den Zahnarzt anzurufen", "create_reminder"),
        ("Zeig mir meine offenen Erinnerungen", "reminders_list"),
        ("Was steht nächste Woche in meinem Kalender?", "calendar_events"),
        ("Trag am Montag um 10 eine Besprechung ein", "create_calendar_event"),
        ("Merk dir, dass ich gegen Nüsse allergisch bin", "remember"),
        ("Worüber haben wir gestern zur Renovierung gesprochen?", "recall"),
        ("Zeichne einen Fuchs im Schnee", "generate_image"),
        ("Mach mir ein Bild von einem Leuchtturm", "generate_image"),
        ("Such die nächste Apotheke", "maps_search"),
        ("Gibt es ein gutes Restaurant in der Innenstadt von Leipzig?", "maps_search"),
        ("Was ist die Telefonnummer von Marta?", "contacts"),
        ("Berechne 15 Prozent von 240 Euro", "calculate"),
        ("Such im Internet die neuesten Nachrichten zum Strompreis", "web_search"),
        ("Was habe ich in die Zwischenablage kopiert?", ClipboardTool.name),
        ("Wer war Clara Zetkin?", "wikipedia"),
        ("Lösche notizen.txt", "delete_file"),
    ]

    /// Written after the word list, to see whether it holds for other wordings.
    static let otherWordings: [(String, String)] = [
        ("Schneit es am Samstag in Garmisch?", "weather"),
        ("Stell mir eine Erinnerung, die Miete zu zahlen", "create_reminder"),
        ("Habe ich am Donnerstag einen Termin?", "calendar_events"),
        ("Wie komme ich zum Bahnhof?", "maps_search"),
        ("Wie viel sind 21 % von 95 Euro?", "calculate"),
        ("Mal mir eine Katze als Bild", "generate_image"),
        ("Was kostet Benzin gerade?", "web_search"),
    ]

    private func missed(_ requests: [(String, String)], budget: Int) -> [String] {
        requests.compactMap { query, wanted in
            guard let name = FinnishToolRoutingTests.catalog.map(AgentPrompt.toolName)
                .first(where: { $0 == wanted || $0.hasPrefix(wanted) }) else {
                return wanted == "delete_file" ? nil : "\(wanted) is not in the catalog"
            }
            let plan = ToolRouter.plan(availableToolLines: FinnishToolRoutingTests.catalog, initialQuery: query, mode: .work,
                                       budget: budget, hasFiles: false)
            return plan.activeToolLines.map(AgentPrompt.toolName).contains(name) ? nil : "\(name): \(query)"
        }
    }

    func testGermanRequestsGetTheirTool() {
        for budget in [12, 10, 5] { XCTAssertEqual(missed(Self.requests, budget: budget), [], "budget \(budget)") }
    }

    /// English words that start like a German one must not pull in its tool.
    func testEnglishWordsAreNotTakenForGerman() {
        for (tool, query) in [("calendar_events", "open the terminal"), (WeatherTool.name, "regenerate that reply"), ("remember", "such a nice day")] {
            XCTAssertEqual(GermanToolWords.score(tool: tool, words: SpanishToolWords.words(in: query)), 0, query)
        }
    }

    func testOtherWordings() {
        for budget in [12, 10] { XCTAssertEqual(missed(Self.otherWordings, budget: budget), [], "budget \(budget)") }
    }
}
