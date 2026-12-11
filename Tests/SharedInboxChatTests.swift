import XCTest
import SwiftUI
import UIKit
@testable import KeelMobile

/// Shares from other apps reach the chat: a link opens a new chat with it in
/// the message box, a file is attached, and each share opens once.
@MainActor
final class SharedInboxChatTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("shared-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func chat() -> LocalChat {
        let chat = LocalChat(transcript: folder.appendingPathComponent("chat").appendingPathComponent("chat.json"))
        chat.sharedInboxRoot = folder.appendingPathComponent("Share")
        return chat
    }

    func testALinkSharedFromSafariOpensOnceThroughItsLink() throws {
        let chat = chat()
        let root = try XCTUnwrap(chat.sharedInboxRoot)
        let item = SharedItem(action: .chat, url: "https://example.com/story")
        try SharedInbox.save(item, in: root)
        XCTAssertTrue(chat.receiveIncomingURL(SharedInbox.link(item.id)))
        XCTAssertEqual(chat.incomingShare, item)
        chat.incomingShare = nil
        chat.checkSharedInbox()
        XCTAssertNil(chat.incomingShare, "an opened share is not offered again")

        chat.openShareInChat(item)
        XCTAssertEqual(chat.incomingDraftPrompt, "Read and summarize https://example.com/story")
        XCTAssertNil(chat.incomingSharedFileURL)
    }

    func testAShareIOSDidNotOpenKeelForIsFoundWhenKeelComesBack() throws {
        let chat = chat()
        let root = try XCTUnwrap(chat.sharedInboxRoot)
        let older = SharedItem(action: .chat, text: "older", createdAt: Date().addingTimeInterval(-60))
        var newer = SharedItem(action: .chat, text: "What does this say?")
        let files = try SharedInbox.prepare(newer.id, in: root)
        try Data("Meeting at 10".utf8).write(to: files.appendingPathComponent("notes.txt"))
        newer.files = ["notes.txt"]
        try SharedInbox.save(older, in: root)
        try SharedInbox.save(newer, in: root)

        chat.sceneDidChange(.active)
        XCTAssertEqual(chat.incomingShare, newer)
        XCTAssertTrue(SharedInbox.pending(in: root).isEmpty, "the older one is dropped, not offered later")

        chat.openShareInChat(newer)
        XCTAssertEqual(chat.incomingDraftPrompt, "What does this say?")
        let attached = try XCTUnwrap(chat.incomingSharedFileURL)
        XCTAssertEqual(try String(contentsOf: attached, encoding: .utf8), "Meeting at 10")
    }

    func testSharedImageUsesOCROnTextOnlyModelAndPixelsOnVisionModel() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let jpeg = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64), format: format).image { ctx in
            UIColor.systemTeal.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }.jpegData(compressionQuality: 0.9))
        let imageURL = folder.appendingPathComponent("receipt.jpg")
        try jpeg.write(to: imageURL)

        let recognizer = MockTextRecognizer(stubbedText: "Total 14.50 EUR")
        let ocrAttachment = try await ImportedFileAttachment.load(from: imageURL, hasVision: false, recognizer: recognizer)
        XCTAssertEqual(recognizer.callCount, 1)
        XCTAssertEqual(ocrAttachment.source, .photoOCR)
        XCTAssertEqual(ocrAttachment.filename, "receipt.txt")
        XCTAssertEqual(ocrAttachment.extractedText, "Total 14.50 EUR")
        XCTAssertNil(ocrAttachment.imageID)

        let photoDir = folder.appendingPathComponent("photos", isDirectory: true)
        let visionAttachment = try await ImportedFileAttachment.load(from: imageURL, hasVision: true, photoDirectory: photoDir)
        XCTAssertEqual(visionAttachment.source, .photo)
        XCTAssertEqual(visionAttachment.filename, "receipt.jpg")
        XCTAssertNotNil(visionAttachment.imageID)
    }

    #if DEBUG && targetEnvironment(simulator)
    func testSharedMovieSuppliesLocalFramesAndCopiesThePlayableClip() async throws {
        let draft = try await ShortVideoDraftFixture.make()
        let chat = chat()
        let root = try XCTUnwrap(chat.sharedInboxRoot)
        let item = SharedItem(action: .chat, files: ["clip.mp4"])
        let shared = try SharedInbox.prepare(item.id, in: root).appendingPathComponent("clip.mp4")
        try FileManager.default.copyItem(at: draft.video, to: shared)
        try SharedInbox.save(item, in: root)
        chat.checkSharedInbox()
        chat.openShareInChat(try XCTUnwrap(chat.incomingShare))

        let photos = folder.appendingPathComponent("photos")
        let recognizer = MockTextRecognizer(stubbedText: "One light still burns")
        let clip = try await ImportedFileAttachment.load(from: XCTUnwrap(chat.incomingSharedFileURL),
                                                         hasVision: true, photoDirectory: photos, recognizer: recognizer)
        XCTAssertEqual(clip.source, .video)
        XCTAssertEqual(clip.filename, "clip.mp4")
        XCTAssertTrue(clip.extractedText.contains("Sampled frames"))
        XCTAssertTrue(clip.extractedText.contains("One light still burns"))
        XCTAssertGreaterThan(recognizer.callCount, 1)
        XCTAssertNotNil(try PhotoAttachment.load(clip, directory: photos))
        let playable = photos.appendingPathComponent("Clips").appendingPathComponent(clip.id.uuidString + ".mp4")
        XCTAssertEqual(try Data(contentsOf: playable), try Data(contentsOf: shared))
    }
    #endif

    func testCarouselShareIsLoadedOnceThroughLink() throws {
        let chat = chat()
        let root = try XCTUnwrap(chat.sharedInboxRoot)
        let item = SharedItem(action: .carousel, text: "Keel slides", photos: ["photo-1.jpg", "photo-2.jpg"])
        try SharedInbox.save(item, in: root)
        XCTAssertTrue(chat.receiveIncomingURL(SharedInbox.link(item.id)))
        XCTAssertEqual(chat.incomingShare, item)
        XCTAssertTrue(SharedInbox.pending(in: root).isEmpty)
    }
}
