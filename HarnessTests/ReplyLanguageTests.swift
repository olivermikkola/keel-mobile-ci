import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ReplyLanguageTests: XCTestCase {
    func testBaseCodeAndNormalization() {
        XCTAssertEqual(ReplyLanguage.baseCode(from: "de-DE"), "de")
        XCTAssertEqual(ReplyLanguage.baseCode(from: "fi_FI"), "fi")
        XCTAssertEqual(ReplyLanguage.baseCode(from: "  FR-ca "), "fr")
        XCTAssertEqual(ReplyLanguage.baseCode(from: "zh-Hans-CN"), "zh")
        XCTAssertEqual(ReplyLanguage.baseCode(from: "123"), "")
        XCTAssertEqual(ReplyLanguage.baseCode(from: ""), "")

        XCTAssertEqual(ReplyLanguage.normalize(""), ReplyLanguage.matchMessage)
        XCTAssertEqual(ReplyLanguage.normalize("  "), ReplyLanguage.matchMessage)
        XCTAssertEqual(ReplyLanguage.normalize("APP"), ReplyLanguage.appLanguage)
        XCTAssertEqual(ReplyLanguage.normalize("de-DE"), "de")
        XCTAssertEqual(ReplyLanguage.normalize("invalid"), ReplyLanguage.matchMessage)
        XCTAssertEqual(ReplyLanguage.normalize("123"), ReplyLanguage.matchMessage)
    }

    func testMatchMessageUsesPreferredOrAppLanguageFallback() {
        XCTAssertEqual(
            ReplyLanguage.instruction(setting: ReplyLanguage.matchMessage, appLanguageCode: "de", preferredLanguageCode: "de-DE"),
            "Reply in the same language as the user's message. If the language is unclear, reply in German."
        )
        XCTAssertEqual(
            ReplyLanguage.instruction(setting: ReplyLanguage.matchMessage, appLanguageCode: "en", preferredLanguageCode: "sv-SE"),
            "Reply in the same language as the user's message. If the language is unclear, reply in Swedish."
        )
        XCTAssertEqual(
            ReplyLanguage.instruction(setting: ReplyLanguage.matchMessage, appLanguageCode: "fr", preferredLanguageCode: nil),
            "Reply in the same language as the user's message. If the language is unclear, reply in French."
        )
        XCTAssertEqual(
            ReplyLanguage.instruction(setting: ReplyLanguage.matchMessage, appLanguageCode: nil, preferredLanguageCode: nil),
            "Reply in the same language as the user's message."
        )
    }

    func testAppLanguageAndExplicitChoice() {
        XCTAssertEqual(
            ReplyLanguage.instruction(setting: ReplyLanguage.appLanguage, appLanguageCode: "de", preferredLanguageCode: "en-US"),
            "Always reply in German."
        )
        XCTAssertEqual(
            ReplyLanguage.instruction(setting: "es", appLanguageCode: "en", preferredLanguageCode: "en-US"),
            "Always reply in Spanish."
        )
        XCTAssertEqual(
            ReplyLanguage.instruction(setting: "ja", appLanguageCode: "en", preferredLanguageCode: "en-US"),
            "Always reply in Japanese."
        )
    }

    func testApplyLeavesPromptUnchangedWhenEmptyAndAppendsBeforeStandingInstructions() throws {
        let base = "You are Keel."
        XCTAssertEqual(ReplyLanguage.apply(instruction: "   ", to: base), base)

        let withLang = ReplyLanguage.apply(
            instruction: ReplyLanguage.instruction(setting: "de", appLanguageCode: "en"),
            to: base
        )
        let full = CustomInstructions.apply("Reply in haiku.", to: withLang)
        let langRange = try XCTUnwrap(full.range(of: "Always reply in German."))
        let customRange = try XCTUnwrap(full.range(of: "Reply in haiku."))
        XCTAssertLessThan(langRange.lowerBound, customRange.lowerBound)
    }

    func testDisplayNameUsesLocaleAndFallback() {
        XCTAssertEqual(ReplyLanguage.displayName(for: "de", in: Locale(identifier: "en_US")), "German")
        XCTAssertEqual(ReplyLanguage.displayName(for: "de", in: Locale(identifier: "de_DE")), "Deutsch")
        XCTAssertEqual(ReplyLanguage.displayName(for: ""), "English")
    }
}
