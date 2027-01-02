import XCTest
@testable import KeelMobile

final class AppTextTests: XCTestCase {
    private func finnish() throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "fi", ofType: "lproj"), "The app ships Finnish")
        return try XCTUnwrap(Bundle(path: path))
    }

    /// The keys are written by hand from the code, so this proves that a text
    /// with values in it is looked up under the key the table uses.
    func testTextsWithValuesAreFoundInFinnish() throws {
        let bundle = try finnish(), locale = Locale(identifier: "fi_FI")
        let name = "LFM3", size = "1,1 Gt", percent = 42, chats = 3, files = 2
        XCTAssertEqual(String(localized: "Download \(name) once (\(size)), then chat offline.", bundle: bundle, locale: locale),
                       "Lataa LFM3 kerran (1,1 Gt), niin voit keskustella ilman verkkoyhteyttä.")
        XCTAssertEqual(String(localized: "Downloading \(percent)%", bundle: bundle, locale: locale), "Ladattu 42%")
        XCTAssertEqual(String(localized: "\(chats) chat\(chats == 1 ? "" : "s") · \(files) file\(files == 1 ? "" : "s")", bundle: bundle, locale: locale),
                       "Keskusteluja: 3 · Tiedostoja: 2")
        XCTAssertEqual(String(localized: "Needs more memory than this \(name) has (\(size)).", bundle: bundle, locale: locale),
                       "Vaatii enemmän muistia kuin tällä laitteella on (1,1 Gt).")
        XCTAssertEqual(bundle.localizedString(forKey: "Waiting for your decision…", value: nil, table: nil), "Odottaa päätöstäsi…")
        XCTAssertNotNil(bundle.path(forResource: "InfoPlist", ofType: "strings"))
    }

    func testSpanishIsInTheApp() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "es", ofType: "lproj"), "The app ships Spanish")
        let bundle = try XCTUnwrap(Bundle(path: path)), locale = Locale(identifier: "es_ES")
        let applied = 2, waiting = 1
        XCTAssertEqual(String(localized: "\(applied) applied · \(waiting) awaiting review", bundle: bundle, locale: locale),
                       "2 aplicados · 1 por revisar")
        XCTAssertEqual(bundle.localizedString(forKey: "How can I help?", value: nil, table: nil), "¿En qué te ayudo?")
    }

    func testGermanAndFrenchAreInTheApp() throws {
        let applied = 2, waiting = 1, chats = 3, files = 2
        for (language, region, counts, totals, question) in [
            ("de", "de_DE", "2 angewendet · 1 zu prüfen", "Chats: 3 · Dateien: 2", "Wie kann ich helfen?"),
            ("fr", "fr_FR", "2 appliquées · 1 à vérifier", "Discussions\u{00A0}: 3 · Fichiers\u{00A0}: 2", "Comment puis-je vous aider\u{00A0}?"),
        ] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), "The app ships \(language)")
            let bundle = try XCTUnwrap(Bundle(path: path)), locale = Locale(identifier: region)
            XCTAssertEqual(String(localized: "\(applied) applied · \(waiting) awaiting review", bundle: bundle, locale: locale), counts)
            XCTAssertEqual(String(localized: "\(chats) chat\(chats == 1 ? "" : "s") · \(files) file\(files == 1 ? "" : "s")", bundle: bundle, locale: locale), totals)
            XCTAssertEqual(bundle.localizedString(forKey: "How can I help?", value: nil, table: nil), question)
            XCTAssertNotNil(bundle.path(forResource: "InfoPlist", ofType: "strings"))
            XCTAssertNotNil(bundle.path(forResource: "AppShortcuts", ofType: "strings"))
        }
    }

    func testTextWithoutATranslationStaysReadable() {
        XCTAssertEqual(AppText.local("A sentence nobody has translated."), "A sentence nobody has translated.")
        XCTAssertEqual(AppText.local(""), "")
    }
}
