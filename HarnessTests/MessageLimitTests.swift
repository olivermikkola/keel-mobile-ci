import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class MessageLimitTests: XCTestCase {
    func testTheLimitGrowsWithTheContextAndNeverShrinks() {
        XCTAssertEqual(MessageLimit.bytes(contextSize: 4_096), 16_384)
        XCTAssertEqual(MessageLimit.bytes(contextSize: 16_384), 32_768)
        XCTAssertEqual(MessageLimit.bytes(contextSize: 32_768), 65_536)
    }

    func testTheRefusalNamesTheLimitAndDoesNotAskForANewChat() {
        let text = MessageLimit.refusal(contextSize: 16_384)
        XCTAssertTrue(text.contains("32 KB"))
        XCTAssertFalse(text.contains("new chat"))
    }
}
