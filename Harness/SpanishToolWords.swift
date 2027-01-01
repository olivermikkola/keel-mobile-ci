import Foundation

/// Spanish words that point to a tool; see `FinnishToolWords`, which this
/// follows. Stems are written so that they do not start common English words.
/// Accents are often left out when typing, so words are compared without them.
enum SpanishToolWords {
    private struct Entry {
        var stems: [String] = []
        var words: Set<String> = []
    }

    private static let entries: [String: Entry] = [
        "search_repo": Entry(stems: ["buscar", "encuentra"], words: ["busca"]),
        "read_file": Entry(stems: ["archivo", "fichero", "adjunt", "apunte"], words: ["lee", "leer", "abre", "abrir"]),
        "list_files": Entry(stems: ["archivos", "ficheros", "carpeta"]),
        "propose_edit": Entry(stems: ["corrige", "corregir", "cambia", "modifica", "actualiza"], words: ["edita", "editar"]),
        "create_file": Entry(stems: ["escribe", "redacta", "guarda", "pagina", "presentacion", "tabla"], words: ["crea", "haz", "hazme"]),
        "delete_file": Entry(stems: ["elimina", "borra"]),
        "rename_file": Entry(stems: ["renombra", "mueve"], words: ["nombre"]),
        "run_sql": Entry(stems: ["promedio", "tabla"], words: ["suma", "cuantos", "cuantas"]),
        ShellTool.name: Entry(stems: ["archivo", "fichero", "comando", "elimina", "borra", "renombra", "mueve"]),
        "read_url": Entry(stems: ["enlace", "articulo"]),
        "web_search": Entry(stems: ["internet", "noticia", "precio", "googlea"], words: ["cuesta", "ultimas", "ultimos"]),
        WikipediaTool.name: Entry(stems: ["wikipedia", "historia", "habitantes", "poblacion"], words: ["quien", "quienes", "capital"]),
        WeatherTool.name: Entry(stems: ["pronostico", "temperatura", "paraguas", "llover", "llueve", "lluvia", "nevar", "nieva", "viento"],
                                words: ["clima", "frio", "calor", "grados", "nieve"]),
        MapsTool.name: Entry(stems: ["restaurante", "cafeteria", "farmacia", "supermercado", "gasolinera", "cercan", "direccion", "museo"],
                             words: ["cerca", "mapa", "ruta", "llegar", "llego", "hotel"]),
        "github_repos": Entry(stems: ["repositorio"]),
        "github_open": Entry(stems: ["repositorio"]),
        "remember": Entry(stems: ["alergi"], words: ["recuerda", "memoriza", "llamo"]),
        "recall": Entry(stems: ["hablamos", "hablabamos", "acordamos", "dijimos"], words: ["anterior", "anteriores", "ayer"]),
        "generate_image": Entry(stems: ["imagen", "dibuj", "ilustra", "fotografia"], words: ["pinta", "logotipo"]),
        "create_short_video": Entry(stems: ["videos", "grabacion"], words: ["video"]),
        "run_shortcut": Entry(stems: ["atajo"], words: ["luces", "luz", "musica"]),
        "calendar_events": Entry(stems: ["calendario", "reunion", "evento"], words: ["cita", "citas", "agenda", "libre"]),
        "create_calendar_event": Entry(stems: ["calendario", "reunion", "evento", "reserva"], words: ["cita", "agenda", "programa"]),
        "reminders_list": Entry(stems: ["recordatori", "pendiente"]),
        "create_reminder": Entry(stems: ["recuerdame", "recordatori", "recordarme", "avisame"]),
        ContactsTools.name: Entry(stems: ["telefono", "contacto", "correo"], words: ["numero"]),
        ClipboardTool.name: Entry(stems: ["portapapeles", "copie", "copiado"]),
        HealthTool.name: Entry(stems: ["caloria", "entrenamiento"], words: ["pasos", "dormi", "dormido", "sueno", "salud"]),
        CalculateTool.name: Entry(stems: ["calcula", "porcentaje", "convierte", "kilometros", "raiz"], words: ["cuanto", "cuantos"]),
    ]

    /// Same points as `FinnishToolWords.score`.
    static func score(tool: String, words: Set<String>) -> Int {
        guard let entry = entries[tool] else { return 0 }
        let hits = words.filter { word in
            entry.words.contains(word) || entry.stems.contains { word.hasPrefix($0) }
        }.count
        return min(hits, 2) * 5
    }

    static func words(in text: String) -> Set<String> {
        let plain = text.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "es_ES"))
        return Set(plain.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
    }
}
