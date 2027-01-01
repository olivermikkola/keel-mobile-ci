import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class SharedInboxTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    func testASavedShareIsPendingUntilOpenedAndKeepsItsFiles() throws {
        let item = SharedItem(action: .video, text: "Ruben at the beach", photos: ["photo-1.jpg", "photo-2.jpg"])
        let folder = try SharedInbox.prepare(item.id, in: root)
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent("photo-1.jpg"))
        XCTAssertTrue(SharedInbox.pending(in: root).isEmpty, "not offered before its manifest is written")
        try SharedInbox.save(item, in: root)
        XCTAssertEqual(SharedInbox.pending(in: root).map(\.id), [item.id])
        XCTAssertEqual(SharedInbox.load(item.id, in: root), item)
        SharedInbox.markOpened(item.id, in: root)
        XCTAssertTrue(SharedInbox.pending(in: root).isEmpty)
        XCTAssertNil(SharedInbox.load(item.id, in: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("photo-1.jpg").path))
    }

    func testOldSharesAreRemovedAndOrderIsOldestFirst() throws {
        let now = Date()
        let old = SharedItem(action: .chat, text: "old", createdAt: now.addingTimeInterval(-SharedInbox.keepFor - 60))
        let first = SharedItem(action: .chat, text: "first", createdAt: now.addingTimeInterval(-120))
        let second = SharedItem(action: .chat, text: "second", createdAt: now.addingTimeInterval(-60))
        for item in [second, old, first] { try SharedInbox.save(item, in: root) }
        XCTAssertEqual(SharedInbox.pending(in: root, now: now).map(\.text), ["first", "second"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: SharedInbox.folder(old.id, in: root).path))
    }

    func testThePromptReadsALinkOrKeepsTheText() {
        XCTAssertEqual(SharedItem(action: .chat, url: "https://example.com/a").prompt, "Read and summarize https://example.com/a")
        XCTAssertEqual(SharedItem(action: .chat, text: " Plan my week ").prompt, "Plan my week")
        XCTAssertEqual(SharedItem(action: .chat, text: "Look at this", url: "https://example.com").prompt, "Look at this\n\nhttps://example.com")
        XCTAssertEqual(SharedItem(action: .chat, text: "See https://example.com", url: "https://example.com").prompt, "See https://example.com")
        XCTAssertNil(SharedItem(action: .chat, files: ["notes.pdf"]).prompt)
    }

    func testVideoLinksAreRecognizedInURLAndTextShares() throws {
        for link in [
            "https://vm.tiktok.com/Z123/", "https://vt.tiktok.com/Z123/",
            "https://www.tiktok.com/t/Z123/", "https://www.tiktok.com/@keel/video/123",
            "https://www.instagram.com/reel/C123/?igsh=abc"
        ] {
            let item = SharedItem(action: .chat, text: "Look at this! <\(link)>")
            XCTAssertEqual(item.socialVideoURL?.absoluteString, link)
            try SharedInbox.save(item, in: root)
            XCTAssertEqual(SharedInbox.load(item.id, in: root)?.socialVideoURL, item.socialVideoURL)
        }
        XCTAssertNil(SharedItem(action: .chat, url: "https://www.tiktok.com/@keel").socialVideoURL)
        XCTAssertNil(SharedItem(action: .chat, url: "https://www.tiktok.com.evil.example/@keel/video/123").socialVideoURL)
        XCTAssertNil(SharedItem(action: .chat, url: "https://www.instagram.com/reel/").socialVideoURL)
    }

    func testAReceivedMovieSurvivesOpeningItsShare() throws {
        let item = SharedItem(action: .chat, files: ["Clip.MOV"])
        let folder = try SharedInbox.prepare(item.id, in: root)
        let file = folder.appendingPathComponent("Clip.MOV")
        let bytes = Data([13, 55, 92])
        try bytes.write(to: file)
        try SharedInbox.save(item, in: root)
        let pending = try XCTUnwrap(SharedInbox.pending(in: root).first)
        XCTAssertTrue(pending.hasMovie)
        SharedInbox.markOpened(item.id, in: root)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testTheLinkOpensTheShare() {
        let id = UUID()
        XCTAssertEqual(IncomingLink.parse(SharedInbox.link(id)), .shared(id))
        XCTAssertNil(IncomingLink.parse(URL(string: "keelmobile://share?id=nope")!))
    }

    func testCarouselShareRoundTripsThroughInbox() throws {
        let item = SharedItem(action: .carousel, text: "Three tips for better photos", photos: ["photo-1.jpg", "photo-2.jpg"])
        try SharedInbox.save(item, in: root)
        XCTAssertEqual(SharedInbox.load(item.id, in: root), item)
        XCTAssertEqual(SharedInbox.pending(in: root), [item])
        SharedInbox.markOpened(item.id, in: root)
        XCTAssertTrue(SharedInbox.pending(in: root).isEmpty)
    }
}
