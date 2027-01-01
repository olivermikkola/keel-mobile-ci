import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

/// The same check as `FinnishToolRoutingTests`, with everyday French requests.
final class FrenchToolRoutingTests: XCTestCase {
    static let requests: [(String, String)] = [
        ("Quel temps fera-t-il demain à Lyon, va-t-il pleuvoir ?", "weather"),
        ("Ai-je besoin d’un parapluie cet après-midi ?", "weather"),
        ("Il fait froid à Lille ?", "weather"),
        ("Rappelle-moi d’appeler le dentiste vendredi", "create_reminder"),
        ("Montre-moi mes rappels en attente", "reminders_list"),
        ("Qu’est-ce que j’ai dans mon calendrier la semaine prochaine ?", "calendar_events"),
        ("Ajoute une réunion lundi à 10 h", "create_calendar_event"),
        ("Souviens-toi que je suis allergique aux noix", "remember"),
        ("De quoi avons-nous parlé hier pour les travaux ?", "recall"),
        ("Dessine un renard dans la neige", "generate_image"),
        ("Fais-moi une image d’un phare", "generate_image"),
        ("Cherche la pharmacie la plus proche", "maps_search"),
        ("Y a-t-il un bon restaurant dans le centre de Nantes ?", "maps_search"),
        ("Quel est le numéro de téléphone de Marta ?", "contacts"),
        ("Calcule 15 pour cent de 240 euros", "calculate"),
        ("Cherche sur Internet les dernières actualités sur l’électricité", "web_search"),
        ("Qu’est-ce que j’ai copié dans le presse-papiers ?", ClipboardTool.name),
        ("Qui était Simone Veil ?", "wikipedia"),
        ("Supprime notes.txt", "delete_file"),
    ]

    /// Written after the word list, to see whether it holds for other wordings.
    static let otherWordings: [(String, String)] = [
        ("Va-t-il neiger à Grenoble samedi ?", "weather"),
        ("Mets-moi un rappel pour payer le loyer", "create_reminder"),
        ("Est-ce que j’ai un rendez-vous jeudi ?", "calendar_events"),
        ("Comment aller à la gare ?", "maps_search"),
        ("Combien font 21 % de 95 euros ?", "calculate"),
        ("Fais un dessin de chat", "generate_image"),
        ("Combien coûte l’essence en ce moment ?", "web_search"),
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

    func testFrenchRequestsGetTheirTool() {
        for budget in [12, 10, 5] { XCTAssertEqual(missed(Self.requests, budget: budget), [], "budget \(budget)") }
    }

    func testOtherWordings() {
        for budget in [12, 10] { XCTAssertEqual(missed(Self.otherWordings, budget: budget), [], "budget \(budget)") }
    }
}
