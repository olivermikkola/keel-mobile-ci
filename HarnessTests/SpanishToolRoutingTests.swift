import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

/// The same check as `FinnishToolRoutingTests`, with everyday Spanish requests.
final class SpanishToolRoutingTests: XCTestCase {
    static let requests: [(String, String)] = [
        ("¿Qué tiempo hará mañana en Sevilla, va a llover?", "weather"),
        ("¿Necesito paraguas esta tarde?", "weather"),
        ("¿Hace frío en Burgos?", "weather"),
        ("Recuérdame llamar al dentista el viernes", "create_reminder"),
        ("Enséñame mis recordatorios pendientes", "reminders_list"),
        ("¿Qué tengo en el calendario la semana que viene?", "calendar_events"),
        ("Añade una reunión el lunes a las 10", "create_calendar_event"),
        ("Recuerda que soy alérgico a los frutos secos", "remember"),
        ("¿De qué hablamos ayer sobre la reforma?", "recall"),
        ("Dibuja un zorro en la nieve", "generate_image"),
        ("Hazme una imagen de un faro", "generate_image"),
        ("Busca la farmacia más cercana", "maps_search"),
        ("¿Hay un buen restaurante en el centro de Valencia?", "maps_search"),
        ("¿Cuál es el teléfono de Marta?", "contacts"),
        ("Calcula el 15 por ciento de 240 euros", "calculate"),
        ("Busca en internet las últimas noticias sobre la luz", "web_search"),
        ("¿Qué he copiado en el portapapeles?", ClipboardTool.name),
        ("¿Quién fue Clara Campoamor?", "wikipedia"),
        ("Elimina notas.txt", "delete_file"),
    ]

    /// Written after the word list, to see whether it holds for other wordings.
    static let otherWordings: [(String, String)] = [
        ("¿Va a nevar en Granada el sábado?", "weather"),
        ("Ponme un recordatorio para pagar el alquiler", "create_reminder"),
        ("¿Tengo alguna cita el jueves?", "calendar_events"),
        ("¿Cómo llego a la estación?", "maps_search"),
        ("¿Cuánto es el 21 % de 95 euros?", "calculate"),
        ("Haz un dibujo de un gato", "generate_image"),
        ("¿Cuánto cuesta ahora la gasolina?", "web_search"),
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

    func testSpanishRequestsGetTheirTool() {
        for budget in [12, 10, 5] { XCTAssertEqual(missed(Self.requests, budget: budget), [], "budget \(budget)") }
    }

    func testOtherWordings() {
        for budget in [12, 10] { XCTAssertEqual(missed(Self.otherWordings, budget: budget), [], "budget \(budget)") }
    }
}
