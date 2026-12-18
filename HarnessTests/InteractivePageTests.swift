import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class InteractivePageTests: XCTestCase {
    func testLoadOnlyWhatTheFinalDocumentUses() {
        let page = WebPreview.document(html: "<script src='a.js'></script>", path: "index.html") { _ in
            "Keel.plot(c, Math.sin); Keel.chart(d, [], []);"
        }
        XCTAssertEqual(InteractivePage.libraries(in: page), [.plot])
        XCTAssertTrue(InteractivePage.libraries(in: "<p>Ordinary notes</p>").isEmpty)
        XCTAssertEqual(InteractivePage.libraries(in: "new THREE.Mesh(); Keel.physics(c, setup); Keel.diagram(d, pairs)"),
                       [.diagram, .physics, .scene])
    }

    func testDirectCreationIsLimitedToSimpleRequestsWithPermission() {
        let catalog = AgentPrompt.localCatalog()
        func draft(_ query: String, tools: [String]? = nil) -> String? {
            InteractivePage.firstDraft(query: query, advice: InteractivePage.guidance(for: query), tools: tools ?? catalog)
        }
        let query = "Make an interactive savings chart with sliders"
        XCTAssertTrue(draft(query)?.contains("<keel-chart") == true)
        XCTAssertFalse(draft(query)?.contains("run_js") == true)
        XCTAssertNil(draft(query, tools: []))
        XCTAssertNil(draft("Make a chart using the latest weather"))
        XCTAssertNil(draft("Make a chart from https://example.com"))
        XCTAssertNil(draft("Read the csv file and make a chart"))
        XCTAssertNil(draft("Explain my chart"))
        XCTAssertEqual(InteractivePage.libraries(in: "<keel-chart></keel-chart><keel-flow></keel-flow>"), [.plot, .diagram])
    }

    func testLiteralValuesAndSequencesRenderWithoutGeneratedScripts() throws {
        let series = try XCTUnwrap(QuickPage.parse("Make an interactive chart of my savings for Jan 120, Feb 220 and Mar 350. Let me change Mar with a slider."))
        XCTAssertTrue(series.html.contains(#"labels="Jan,Feb,Mar" values="120,220,350""#))
        XCTAssertTrue(try XCTUnwrap(QuickPage.parse("Draw a bar chart: A=-3.75, B=8.4")).html.contains("-3.75,8.4"))
        XCTAssertTrue(try XCTUnwrap(QuickPage.parse("Build a diagram showing the steps of my trip from Turku to Helsinki to Tallinn.")).html.contains("Turku,Helsinki,Tallinn"))
        XCTAssertTrue(try XCTUnwrap(QuickPage.parse("Draw a flowchart: Sketch → Plan → Build")).html.contains("Sketch,Plan,Build"))
        for query in ["Make a chart: X 1, Y 2 and email the results", "Make a chart: X 1, Y 3%", "Make a chart: x 1, x 5", "Draw a diagram: A -> <script>", "Make a diagram: A to B and save", "Make a pie chart: A 1, B 2"] {
            XCTAssertNil(QuickPage.parse(query), query)
        }
    }

    func testAdviceIsRelevantToTheCurrentRequest() {
        XCTAssertEqual(InteractivePage.guidance(for: "tell me a joke"), "")
        XCTAssertEqual(InteractivePage.guidance(for: "Give me three dinner ideas"), "")
        XCTAssertEqual(InteractivePage.guidance(for: "Explain gravity"), "")
        XCTAssertEqual(InteractivePage.guidance(for: "What is the plot of Hamlet?"), "")
        XCTAssertEqual(InteractivePage.guidance(for: "Write a short story about a magic cube"), "")
        XCTAssertEqual(InteractivePage.guidance(for: "Make a 3D printable phone stand"), "")
        XCTAssertTrue(InteractivePage.guidance(for: "Build a Three.js scene").contains("THREE"))
        let advice = InteractivePage.guidance(for: "Plot sin(x) and make an interactive diagram")
        XCTAssertTrue(advice.contains("Keel.plot"))
        XCTAssertTrue(advice.contains("Keel.diagram"))
        XCTAssertFalse(advice.contains("THREE"))
        XCTAssertTrue(InteractivePage.guidance(for: "make a rotating 3D cube").contains("THREE"))
    }
}
