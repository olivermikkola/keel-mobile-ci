import Foundation

/// French words that point to a tool; see `SpanishToolWords`, which this
/// follows. Words are compared without accents.
enum FrenchToolWords {
    private struct Entry {
        var stems: [String] = []
        var words: Set<String> = []
    }

    private static let entries: [String: Entry] = [
        "search_repo": Entry(stems: ["cherche"], words: ["trouve"]),
        "read_file": Entry(stems: ["fichier", "joint"], words: ["lis", "lire", "ouvre", "ouvrir"]),
        "list_files": Entry(stems: ["fichiers"], words: ["dossier", "dossiers"]),
        "propose_edit": Entry(stems: ["corrige", "modifi", "remplac"], words: ["change", "mets"]),
        "create_file": Entry(stems: ["ecris", "redige", "enregistr", "tableau", "diapositive"], words: ["cree", "fais", "site"]),
        "delete_file": Entry(stems: ["supprim", "efface"]),
        "rename_file": Entry(stems: ["renomm", "deplac"]),
        "run_sql": Entry(stems: ["moyenne", "tableau"], words: ["somme", "combien"]),
        ShellTool.name: Entry(stems: ["fichier", "commande", "supprim", "efface", "renomm", "deplac"]),
        "read_url": Entry(stems: ["lien"], words: ["article"]),
        "web_search": Entry(stems: ["internet", "actualite", "googl"], words: ["prix", "coute", "dernieres", "derniers"]),
        WikipediaTool.name: Entry(stems: ["wikipedia", "histoire", "habitants", "capitale"], words: ["qui"]),
        WeatherTool.name: Entry(stems: ["temperature", "parapluie", "pluie", "pleuvoir", "pleut", "neige"], words: ["meteo", "froid", "chaud", "vent", "degres", "temps"]),
        MapsTool.name: Entry(stems: ["restaurant", "pharmacie", "supermarche", "adresse", "itineraire", "musee"], words: ["gare", "proche", "pres", "carte", "hotel", "aller"]),
        "github_repos": Entry(stems: ["repositor"]),
        "github_open": Entry(stems: ["repositor"]),
        "remember": Entry(stems: ["souviens", "allergique"], words: ["retiens"]),
        "recall": Entry(stems: ["precedent"], words: ["hier", "parle"]),
        "generate_image": Entry(stems: ["dessin", "image", "illustre"], words: ["peins", "logo", "photo"]),
        "create_short_video": Entry(stems: ["enregistrement"], words: ["video", "videos"]),
        "run_shortcut": Entry(stems: ["raccourci"], words: ["lumiere", "lumieres", "musique"]),
        "calendar_events": Entry(stems: ["calendrier", "reunion", "evenement"], words: ["rendez", "rdv", "agenda"]),
        "create_calendar_event": Entry(stems: ["calendrier", "reunion", "evenement"], words: ["rendez", "rdv", "agenda", "ajoute"]),
        "reminders_list": Entry(stems: ["rappels"]),
        "create_reminder": Entry(stems: ["rappel"]),
        ContactsTools.name: Entry(stems: ["telephone", "contacts"], words: ["numero"]),
        ClipboardTool.name: Entry(stems: ["papiers", "copie"]),
        HealthTool.name: Entry(stems: ["calorie", "entrainement", "sommeil"], words: ["pas", "dormi", "sante"]),
        CalculateTool.name: Entry(stems: ["calcul", "pourcent", "convert", "kilometre"], words: ["combien", "racine"]),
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
