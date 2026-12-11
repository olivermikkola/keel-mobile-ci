import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ChatTitleTests: XCTestCase {
    func testKeepsAPlainTitle() {
        XCTAssertEqual(ChatTitle.parse("Ruben the funny dog video"), "Ruben the funny dog video")
        XCTAssertEqual(ChatTitle.parse("  weekend trip plan \n"), "Weekend trip plan")
    }

    func testStripsQuotesLabelsAndMarkdown() {
        XCTAssertEqual(ChatTitle.parse("\"Budget for March\""), "Budget for March")
        XCTAssertEqual(ChatTitle.parse("Title: Fix the login page."), "Fix the login page")
        XCTAssertEqual(ChatTitle.parse("**Sourdough starter help**"), "Sourdough starter help")
        XCTAssertEqual(ChatTitle.parse("“Tokyo itinerary”\nHere is why…"), "Tokyo itinerary")
    }

    func testStripsTheLabelSpellingsSmallModelsUse() {
        // Qwen3 0.6B on an iPhone XR, build 153.
        XCTAssertEqual(ChatTitle.parse("Chat_title: \"Hi there!\""), "Hi there!")
        XCTAssertEqual(ChatTitle.parse("chat title: dog names"), "Dog names")
        XCTAssertEqual(ChatTitle.parse("**Title:** Trip plan"), "Trip plan")
        XCTAssertEqual(ChatTitle.parse("Title - Budget for March"), "Budget for March")
        XCTAssertEqual(ChatTitle.parse("# Sourdough help"), "Sourdough help")
        // A title that only contains the word keeps it.
        XCTAssertEqual(ChatTitle.parse("Title ideas for my essay"), "Title ideas for my essay")
        XCTAssertEqual(ChatTitle.parse("Subtitles in iMovie"), "Subtitles in iMovie")
        XCTAssertEqual(ChatTitle.parse("Title-case rules"), "Title-case rules")
    }

    func testUsesTheTextAfterFinishedReasoning() {
        XCTAssertEqual(ChatTitle.parse("<think>about dogs</think>\nDog names"), "Dog names")
        XCTAssertNil(ChatTitle.parse("<think>still thinking about the"))
    }

    /// The template opened `<think>` in the prompt, so only the closing tag is
    /// in the reply. These are titles an iPhone 15 Pro showed in the sidebar.
    func testUsesTheTextAfterAClosingTagWithoutItsOpening() {
        XCTAssertEqual(ChatTitle.parse("Late Arrival Update</think>Late Arrival Update"), "Late Arrival Update")
        XCTAssertEqual(ChatTitle.parse("Weekend Trip Packing List</think>Weekend Trip Packing List"), "Weekend Trip Packing List")
        XCTAssertEqual(ChatTitle.parse("thinking about it\n</think>\n\nDog names"), "Dog names")
        XCTAssertNil(ChatTitle.parse("Late Arrival Update</think>"))
    }

    func testRejectsLeftoverMarkup() {
        XCTAssertNil(ChatTitle.parse("Trip plan</answer>"))
        XCTAssertNil(ChatTitle.parse("<title>Trip plan</title>"))
        XCTAssertEqual(ChatTitle.parse("Is 3 < 5 > 2"), "Is 3 < 5 > 2")
    }

    func testRejectsWhatIsNotATitle() {
        XCTAssertNil(ChatTitle.parse(""))
        XCTAssertNil(ChatTitle.parse("…"))
        XCTAssertNil(ChatTitle.parse("<tool_call>{\"name\":\"x\"}</tool_call>"))
        XCTAssertNil(ChatTitle.parse("This chat is about planning a long trip through Japan with a lot of stops"))
        XCTAssertNil(ChatTitle.parse(String(repeating: "a", count: 61)))
    }

    func testOnlyTheFirstExchangeIsTitled() {
        XCTAssertTrue(ChatTitle.isFirstExchange(userMessages: 1))
        XCTAssertFalse(ChatTitle.isFirstExchange(userMessages: 2))
        XCTAssertFalse(ChatTitle.isFirstExchange(userMessages: 0))
    }
}
