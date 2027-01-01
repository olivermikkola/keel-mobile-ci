import Combine
import XCTest
@testable import KeelMobile

@MainActor
final class ControlTests: XCTestCase {
    /// iOS runs these in the app when a Control Center button is tapped. The
    /// app under test takes a request as soon as it sees it, so listen for them.
    func testControlsAskForTheirOwnKindOfChat() async throws {
        var asked: [IntentRequest] = []
        let listener = IntentInbox.shared.$pending.sink { if let request = $0 { asked.append(request) } }
        defer { listener.cancel(); IntentInbox.shared.pending = nil }
        _ = try await NewKeelChatIntent().perform()
        _ = try await TalkToKeelIntent().perform()
        XCTAssertEqual(asked, [.newChat, .talk])
    }
}
