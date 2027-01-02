import Foundation

/// Finnish words that point to a tool, for `DynamicToolSelector`.
///
/// Its keywords are English, so a Finnish request matched nothing and the
/// weather or calendar tool stayed out of the prompt. Finnish words change
/// their endings ("sää", "säästä", "kalenterissani"), so a stem matches the
/// start of a word. Short words that would also start other words, in Finnish
/// or in English, are listed whole in `words`.
enum FinnishToolWords {
    private struct Entry {
        var stems: [String] = []
        var words: Set<String> = []
    }

    private static let entries: [String: Entry] = [
        "search_repo": Entry(stems: ["etsi", "löydä"], words: ["hae"]),
        "read_file": Entry(stems: ["tiedosto", "liitte", "muistiinpano"], words: ["lue", "avaa"]),
        "list_files": Entry(stems: ["tiedosto", "kansio"], words: ["listaa"]),
        "propose_edit": Entry(stems: ["muokkaa", "korjaa", "muuta", "vaihda", "päivitä"]),
        "create_file": Entry(stems: ["kirjoita", "tallenna", "nettisivu", "verkkosivu", "esitykse", "taulukko", "taulukon"], words: ["luo", "tee", "laadi"]),
        "delete_file": Entry(stems: ["poista"]),
        "rename_file": Entry(stems: ["nimeä", "siirrä"]),
        "run_sql": Entry(stems: ["yhteensä", "keskiarvo", "taulukko", "taulukon", "taulukos", "summa"], words: ["montako", "paljonko"]),
        "run_js": Entry(stems: ["laskelma"]),
        ShellTool.name: Entry(stems: ["tiedosto", "komento", "poista", "nimeä", "siirrä"]),
        "read_url": Entry(stems: ["linkki", "linki", "artikkeli"]),
        "web_search": Entry(stems: ["netistä", "verkosta", "googla", "uutis", "uusim", "hinta", "hinna"], words: ["netti"]),
        WikipediaTool.name: Entry(stems: ["wikipedia", "historia", "väkiluku", "väkiluvu", "pääkaupun"], words: ["kuka", "ketkä"]),
        WeatherTool.name: Entry(stems: ["sääennuste", "säätila", "ennuste", "lämpötila", "sateenvarjo", "sataa", "sada", "satee", "lumisade", "lumisat", "pakkas", "tuulee", "tuuli", "kylmä", "lämmin", "lämmint", "helle"],
                                words: ["sää", "säätä", "säästä", "säät", "säässä", "sade", "lunta", "räntää"]),
        MapsTool.name: Entry(stems: ["ravintola", "kahvila", "apteek", "hotelli", "lähin", "lähim", "lähell", "lähistö", "osoit", "kartta", "karta", "museo", "ruokakaup", "huoltoasem", "reitti", "reiti", "pääsen", "pääsee"]),
        "github_repos": Entry(stems: ["githubi", "repositorio", "repoi", "reponi"]),
        "github_open": Entry(stems: ["githubi", "repositorio", "repoi", "reponi"]),
        "remember": Entry(stems: ["mieleesi", "mielessä", "allergi", "nimeni"], words: ["muista", "muistathan"]),
        "recall": Entry(stems: ["puhuimme", "puhuttiin", "keskustel", "juttelimme", "viimeksi", "aiemmin", "aikaisemmin", "sovimme"], words: ["muistatko"]),
        "generate_image": Entry(stems: ["kuva", "kuvitu", "piirrä", "piirro", "maalau", "logo"]),
        "create_short_video": Entry(stems: ["video", "lyhytvideo"]),
        "run_shortcut": Entry(stems: ["pikakomen", "oikotie", "valot", "musiik"]),
        "calendar_events": Entry(stems: ["kalenteri", "tapaami", "palaver", "kokou", "menoja", "menot", "aikataulu", "vapaa"]),
        "create_calendar_event": Entry(stems: ["kalenteriin", "tapaami", "palaver", "kokou", "varaa"], words: ["sovi"]),
        "reminders_list": Entry(stems: ["muistutuks", "muistutus", "tehtävälista", "tehtäväni"]),
        "create_reminder": Entry(stems: ["muistuta", "muistutus", "muistutuks"]),
        ContactsTools.name: Entry(stems: ["puhelinnumero", "yhteystie", "sähköpostiosoi", "soita"], words: ["numero"]),
        ClipboardTool.name: Entry(stems: ["leikepöyd", "kopioi"]),
        HealthTool.name: Entry(stems: ["askel", "askee", "nukuin", "terveys", "treeni", "kalori", "liikun"], words: ["uni", "unta", "uneni"]),
        CalculateTool.name: Entry(stems: ["laske", "prosent", "muunna", "kilometrei", "neliöjuur", "celsius", "fahrenheit"], words: ["paljonko"]),
    ]

    /// Points for a request, as many as one English keyword earns (3, and 2 as a token) per word.
    /// Two at most, so a long message does not outrank the chat's context.
    static func score(tool: String, words: Set<String>) -> Int {
        guard let entry = entries[tool] else { return 0 }
        let hits = words.filter { word in
            entry.words.contains(word) || entry.stems.contains { word.hasPrefix($0) }
        }.count
        return min(hits, 2) * 5
    }

    static func words(in text: String) -> Set<String> {
        // "a" with dots can arrive as one character or as two.
        Set(text.precomposedStringWithCanonicalMapping.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
    }
}
