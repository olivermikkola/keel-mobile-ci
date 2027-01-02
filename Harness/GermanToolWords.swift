import Foundation

/// German words that point to a tool; see `SpanishToolWords`, which this
/// follows. "Termin" and "Regen" are whole words, since "terminal" and
/// "regenerate" start the same way. Words are compared without accents.
enum GermanToolWords {
    private struct Entry {
        var stems: [String] = []
        var words: Set<String> = []
    }

    private static let entries: [String: Entry] = [
        "search_repo": Entry(stems: ["durchsuch"], words: ["suche", "suchen", "finde"]),
        "read_file": Entry(stems: ["datei", "angehangt", "notizen"], words: ["lies", "lesen", "offne"]),
        "list_files": Entry(stems: ["dateien", "ordner"]),
        "propose_edit": Entry(stems: ["korrigier", "aktualisier", "bearbeit"], words: ["andere", "ersetze"]),
        "create_file": Entry(stems: ["schreib", "webseite", "prasentation", "tabelle", "entwirf"], words: ["erstelle", "mach", "speichere"]),
        "delete_file": Entry(stems: ["losch"], words: ["entferne"]),
        "rename_file": Entry(stems: ["umbenenn", "verschieb"], words: ["benenne"]),
        "run_sql": Entry(stems: ["durchschnitt", "tabelle"], words: ["summe", "viele"]),
        ShellTool.name: Entry(stems: ["datei", "befehl", "losch", "umbenenn", "verschieb"]),
        "read_url": Entry(stems: ["artikel", "webseite"]),
        "web_search": Entry(stems: ["internet", "nachrichten", "googl", "neuigkeit"], words: ["preis", "kostet", "aktuelle", "aktuellen", "neueste", "neuesten"]),
        WikipediaTool.name: Entry(stems: ["wikipedia", "geschichte", "einwohner", "hauptstadt"], words: ["wer"]),
        WeatherTool.name: Entry(stems: ["wetter", "vorhersage", "temperatur", "regenschirm", "regnet", "schnei", "schnee"], words: ["kalt", "warm", "wind", "regen", "gewitter"]),
        MapsTool.name: Entry(stems: ["restaurant", "apotheke", "supermarkt", "tankstelle", "bahnhof", "adresse", "museum", "wegbeschreibung"], words: ["cafe", "nachste", "nahe", "karte", "route"]),
        "github_repos": Entry(stems: ["repositor"]),
        "github_open": Entry(stems: ["repositor"]),
        "remember": Entry(stems: ["allergisch"], words: ["merke", "merk"]),
        "recall": Entry(stems: ["gesprochen", "besprochen", "vereinbart"], words: ["gestern", "fruher", "neulich"]),
        "generate_image": Entry(stems: ["zeichn", "bild", "illustrier"], words: ["foto", "logo"]),
        "create_short_video": Entry(stems: ["kurzvideo", "aufnahme"], words: ["video", "videos"]),
        "run_shortcut": Entry(stems: ["kurzbefehl"], words: ["licht", "lichter", "musik"]),
        "calendar_events": Entry(stems: ["kalender", "besprechung"], words: ["termin", "termine", "termins", "treffen"]),
        "create_calendar_event": Entry(stems: ["kalender", "besprechung"], words: ["termin", "termine", "termins", "treffen", "trage"]),
        "reminders_list": Entry(stems: ["erinnerung"], words: ["offene", "offenen"]),
        "create_reminder": Entry(stems: ["erinner"]),
        ContactsTools.name: Entry(stems: ["telefon", "kontakt"], words: ["nummer"]),
        ClipboardTool.name: Entry(stems: ["zwischenablage", "kopiert"]),
        HealthTool.name: Entry(stems: ["kalorien", "schritte", "gesundheit"], words: ["geschlafen", "schlaf", "training"]),
        CalculateTool.name: Entry(stems: ["berechn", "prozent", "kilometer", "wurzel"], words: ["rechne", "viel"]),
    ]

    /// Same points as `FinnishToolWords.score`; `words` come from `SpanishToolWords.words`.
    static func score(tool: String, words: Set<String>) -> Int {
        guard let entry = entries[tool] else { return 0 }
        let hits = words.filter { word in
            entry.words.contains(word) || entry.stems.contains { word.hasPrefix($0) }
        }.count
        return min(hits, 2) * 5
    }
}
