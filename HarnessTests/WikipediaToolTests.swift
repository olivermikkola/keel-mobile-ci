import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class WikipediaToolTests: XCTestCase {
    func testArgumentsAndLanguageValidation() throws {
        let basic = try WikipediaTool.arguments(["query": "  Turku Castle  "])
        XCTAssertEqual(basic.query, "Turku Castle")
        XCTAssertEqual(basic.language, "en")

        let finnish = try WikipediaTool.arguments(["query": "Turku", "language": " FI "])
        XCTAssertEqual(finnish.language, "fi")

        XCTAssertThrowsError(try WikipediaTool.arguments(["query": ""])) {
            XCTAssertEqual($0 as? WikipediaTool.Problem, .query)
        }
        XCTAssertThrowsError(try WikipediaTool.arguments(["query": "Turku", "language": "en.evil.com"])) {
            XCTAssertEqual($0 as? WikipediaTool.Problem, .language)
        }
        XCTAssertThrowsError(try WikipediaTool.arguments(["query": "Turku", "extra": "1"])) {
            XCTAssertEqual($0 as? WikipediaTool.Problem, .badArguments)
        }
    }

    func testRequestBuildsSafeWikimediaEndpoint() throws {
        let request = try WikipediaTool.request(query: "Helsinki", language: "fi")
        XCTAssertEqual(request.url?.scheme, "https")
        XCTAssertEqual(request.url?.host, "fi.wikipedia.org")
        XCTAssertEqual(request.url?.path, "/w/api.php")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(request.timeoutInterval, WikipediaTool.timeout)
        XCTAssertTrue(request.value(forHTTPHeaderField: "User-Agent")?.contains("KeelMobile") == true)
    }

    func testResultsSortByIndexAndRenderWithinBudget() throws {
        let json = Data(#"""
        {
          "query": {
            "pages": [
              {"index": 2, "title": "Second", "fullurl": "https://en.wikipedia.org/wiki/Second", "extract": "Second extract."},
              {"index": 1, "title": "Turku", "fullurl": "https://en.wikipedia.org/wiki/Turku", "extract": "Turku is a city on the southwest coast of Finland."},
              {"index": 3, "title": "Bad", "fullurl": "javascript:alert(1)", "extract": "Ignored"}
            ]
          }
        }
        """#.utf8)
        let articles = try WikipediaTool.results(from: json, status: 200)
        XCTAssertEqual(articles.count, 2)
        XCTAssertEqual(articles[0].title, "Turku")
        XCTAssertEqual(articles[1].title, "Second")

        let rendered = WikipediaTool.render(articles, query: "Turku")
        XCTAssertTrue(rendered.contains("1. Turku"))
        XCTAssertTrue(rendered.contains("https://en.wikipedia.org/wiki/Turku"))
        XCTAssertLessThanOrEqual(rendered.utf8.count, WikipediaTool.textLimit)
        XCTAssertEqual(WikipediaTool.render([], query: "xyz"), "No Wikipedia articles found for \"xyz\".")
    }

    func testErrorStatusesAndSchemaAndRegistry() throws {
        XCTAssertThrowsError(try WikipediaTool.results(from: Data(), status: 429)) {
            XCTAssertEqual($0 as? WikipediaTool.Problem, .rateLimited)
        }
        XCTAssertThrowsError(try WikipediaTool.results(from: Data(), status: 503)) {
            XCTAssertEqual($0 as? WikipediaTool.Problem, .unavailable(503))
        }
        XCTAssertThrowsError(try WikipediaTool.results(from: Data("not-json".utf8), status: 200)) {
            XCTAssertEqual($0 as? WikipediaTool.Problem, .format)
        }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(WikipediaTool.tool.utf8)) as? [String: Any])
        let function = try XCTUnwrap(object["function"] as? [String: Any])
        XCTAssertEqual(function["name"] as? String, WikipediaTool.name)
        XCTAssertTrue(ToolRegistry.isAllowedToolName(WikipediaTool.name))
        XCTAssertEqual(ToolRegistry.category(for: WikipediaTool.name), .web)
        XCTAssertEqual(ToolRegistry.safety(for: WikipediaTool.name), .approvalRequired)
        XCTAssertEqual(TurnTaint.effect(ofTool: WikipediaTool.name), TurnTaint(outsideText: true))
    }

    func testLongCJKExtractTruncatesToUTF8BudgetInsteadOfReturningZeroArticles() {
        let longCJK = String(repeating: "東京", count: 600) // 1,200 chars, 3,600 UTF-8 bytes (> 3,000 byte budget)
        let article = WikipediaTool.Article(
            title: "東京",
            url: URL(string: "https://ja.wikipedia.org/wiki/%E6%9D%B1%E4%BA%AC")!,
            extract: longCJK
        )
        let rendered = WikipediaTool.render([article], query: "東京")
        XCTAssertTrue(rendered.contains("1. 東京"))
        XCTAssertTrue(rendered.contains("…"))
        XCTAssertLessThanOrEqual(rendered.utf8.count, WikipediaTool.textLimit)
    }
}
