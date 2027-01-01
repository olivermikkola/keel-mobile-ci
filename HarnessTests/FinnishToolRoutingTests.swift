import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

/// A chat with many tools shows the model only the most likely ones. These are
/// everyday Finnish requests, with the inflected words people really write.
final class FinnishToolRoutingTests: XCTestCase {
    static let requests: [(String, String)] = [
        ("Millainen sää Turussa on huomenna?", "weather"),
        ("Tarvitsenko sateenvarjoa iltapäivällä?", "weather"),
        ("Kuinka kylmä Oulussa on viikonloppuna?", "weather"),
        ("Muistuta minua soittamaan hammaslääkärille perjantaina", "create_reminder"),
        ("Laita muistutus laskun maksamisesta", "create_reminder"),
        ("Näytä avoimet muistutukseni", "reminders_list"),
        ("Mitä kalenterissani on ensi viikolla?", "calendar_events"),
        ("Onko minulla tapaamisia torstaina?", "calendar_events"),
        ("Lisää kalenteriin palaveri maanantaille kello 10", "create_calendar_event"),
        ("Varaa aika parturille tiistaiksi klo 15", "create_calendar_event"),
        ("Muista, että olen allerginen pähkinöille", "remember"),
        ("Paina mieleesi, että tyttäreni nimi on Aada", "remember"),
        ("Mitä puhuimme viimeksi remontista?", "recall"),
        ("Piirrä kuva ketusta lumihangessa", "generate_image"),
        ("Tee minulle kuvitus joulukorttiin", "generate_image"),
        ("Etsi lähin apteekki", "maps_search"),
        ("Missä on hyvä ravintola Tampereen keskustassa?", "maps_search"),
        ("Mikä on Laineen Markun puhelinnumero?", "contacts"),
        ("Laske 15 prosenttia 240 eurosta", "calculate"),
        ("Muunna 30 mailia kilometreiksi", "calculate"),
        ("Etsi netistä uusimmat uutiset sähkön hinnasta", "web_search"),
        ("Mitä kopioin äsken leikepöydälle?", ClipboardTool.name),
        ("Kuka oli Minna Canth?", "wikipedia"),
        ("Poista vanha muistio.txt", "delete_file"),
        ("Nimeä tiedosto uudelleen", "rename_file"),
    ]

    static var catalog: [String] {
        AgentPrompt.localCatalog(mode: .work, webSearch: true, github: true, memory: true, image: true, shortVideo: true,
                                 recall: true, shortcuts: ["Kotiin"], calendar: true, contacts: true, clipboard: true,
                                 calculate: true, weather: true, maps: true)
    }

    private func missed(_ requests: [(String, String)] = FinnishToolRoutingTests.requests, budget: Int) -> [String] {
        requests.compactMap { query, wanted in
            // Some tools stand in for others (shell replaces rename and delete).
            guard let name = Self.catalog.map(AgentPrompt.toolName).first(where: { $0 == wanted || $0.hasPrefix(wanted) }) else {
                return ["delete_file", "rename_file"].contains(wanted) ? nil : "\(wanted) is not in the catalog"
            }
            let plan = ToolRouter.plan(availableToolLines: Self.catalog, initialQuery: query, mode: .work, budget: budget, hasFiles: false)
            return plan.activeToolLines.map(AgentPrompt.toolName).contains(name) ? nil : "\(name): \(query)"
        }
    }

    func testFinnishRequestsGetTheirTool() {
        for budget in [12, 10, 5] {
            let gone = missed(budget: budget)
            XCTAssertEqual(gone, [], "budget \(budget)")
        }
    }

    /// Written after the word list, to see whether it holds for other wordings.
    static let otherWordings: [(String, String)] = [
        ("Sataako huomenna Helsingissä?", "weather"),
        ("Paljonko pakkasta on Rovaniemellä?", "weather"),
        ("Muistutathan minua ottamaan lääkkeet kello 8", "create_reminder"),
        ("Milloin seuraava kokoukseni on?", "calendar_events"),
        ("Olenko vapaa keskiviikkona?", "calendar_events"),
        ("Pidä mielessä, että en syö lihaa", "remember"),
        ("Mistä juttelimme eilen?", "recall"),
        ("Haluaisin kuvan vanhasta majakasta", "generate_image"),
        ("Onko lähistöllä kahvilaa?", "maps_search"),
        ("Miten pääsen rautatieasemalle?", "maps_search"),
        ("Mikä on Liisan numero?", "contacts"),
        ("Paljonko on 18 % 95 eurosta?", "calculate"),
        ("Mitä maailmalla tapahtuu tänään?", "web_search"),
        ("Milloin Turun linna rakennettiin?", "wikipedia"),
    ]

    func testOtherWordings() {
        for budget in [12, 10] {
            XCTAssertEqual(missed(Self.otherWordings, budget: budget), [], "budget \(budget)")
        }
    }

    /// Finnish stems must not push out the tool an English request needs.
    func testEnglishRequestsKeepTheirTool() {
        let english = [("What is the weather like in Turku today?", "weather"), ("Remind me to call mum", "create_reminder"),
                       ("Find a coffee place nearby", "maps_search"), ("Draw a picture of a fox", "generate_image"),
                       ("Remember that I am allergic to nuts", "remember"), ("What is in my calendar this week?", "calendar_events")]
        for budget in [12, 10, 5] { XCTAssertEqual(missed(english, budget: budget), [], "budget \(budget)") }
    }
}
