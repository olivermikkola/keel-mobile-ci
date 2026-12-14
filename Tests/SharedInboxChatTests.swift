import AVFoundation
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

        let recognizer = MockTextRecognizer(stubbedText: "One light still burns")
        let clip = try await ImportedFileAttachment.load(from: XCTUnwrap(chat.incomingSharedFileURL),
                                                         hasVision: true, recognizer: recognizer)
        defer { chat.discardPendingMedia([clip]) }
        XCTAssertEqual(clip.source, .video)
        XCTAssertEqual(clip.filename, "clip.mp4")
        XCTAssertTrue(clip.extractedText.contains("Sampled frames"))
        XCTAssertTrue(clip.extractedText.contains("One light still burns"))
        XCTAssertGreaterThan(recognizer.callCount, 1)
        XCTAssertNotNil(try PhotoAttachment.load(clip))
        let playable = ClipAttachment.clipURL(for: clip)
        XCTAssertEqual(try Data(contentsOf: playable), try Data(contentsOf: shared))

        // The inbox copy can go away once the chat has the original.
        SharedInbox.remove(item.id, in: root)
        let reference = AttachmentPromptFormatter.clipReference(clip)
        let voice = StandInVoice()
        let call = """
        <tool_call>
        <function=create_short_video>
        <parameter=path>
        narrated.mp4
        </parameter>
        <parameter=scenes>
        clip: \(reference)
        say: One light still burns.
        </parameter>
        </function>
        </tool_call>
        """
        let model = ScriptedVisionModel(["I see the lighthouse.", call, "I made the narrated video."])
        let transcript = folder.appendingPathComponent("narrate/chat.json")
        let modelChoice = try XCTUnwrap(LocalModel.catalog.first { $0.visionFile != nil })
        let first = LocalChat(transcript: transcript, generator: model, narration: { voice })
        XCTAssertTrue(first.send("What’s in this clip?", attachments: [clip], model: modelChoice, path: transcript))
        try await finish(first)

        let reopened = LocalChat(transcript: transcript, generator: model, narration: { voice })
        XCTAssertTrue(reopened.send("Create a short video narration off it.", model: modelChoice, path: transcript))
        try await finish(reopened)
        let prompts = await model.prompts
        XCTAssertTrue(prompts[1].contains("Clip reference for create_short_video: \(reference)"))
        let result = try XCTUnwrap(reopened.messages.first { $0.video != nil }, reopened.messages.map(\.text).joined(separator: "\n"))
        let name = try XCTUnwrap(result.video)
        let output = try XCTUnwrap(reopened.shortVideoDraft(for: name))
        defer {
            try? FileManager.default.removeItem(at: output.video)
            try? FileManager.default.removeItem(at: ShortVideoStore.manifestURL(name))
        }
        let source = AVURLAsset(url: playable)
        let resultAsset = AVURLAsset(url: output.video)
        let sourceDuration = try await source.load(.duration).seconds
        let actualDuration = try await resultAsset.load(.duration).seconds
        XCTAssertEqual(actualDuration, sourceDuration, accuracy: 0.1)
        let audio = try await resultAsset.loadTracks(withMediaType: .audio)
        let audioDuration = try await XCTUnwrap(audio.first).load(.timeRange).duration.seconds
        XCTAssertEqual(audio.count, 1)
        XCTAssertEqual(audioDuration, 1.2, accuracy: 0.1)
        XCTAssertTrue(result.text.contains("clip: \(reference)"))

        // Check the output still contains the original footage well after the voice ends.
        let second = CMTime(seconds: sourceDuration * 0.65, preferredTimescale: 600)
        let inputGenerator = AVAssetImageGenerator(asset: source)
        let outputGenerator = AVAssetImageGenerator(asset: resultAsset)
        for generator in [inputGenerator, outputGenerator] {
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 128, height: 128)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
        }
        let inputFrame = try await inputGenerator.image(at: second).image
        let outputFrame = try await outputGenerator.image(at: second).image
        let sourcePNG = try XCTUnwrap(UIImage(cgImage: inputFrame).pngData())
        let outputPNG = try XCTUnwrap(UIImage(cgImage: outputFrame).pngData())
        XCTAssertEqual(outputPNG, sourcePNG, "the encoded footage is passed through")
        let visual = XCTAttachment(image: UIImage(cgImage: outputFrame))
        visual.name = "Narrated clip output frame"
        visual.lifetime = .keepAlways
        add(visual)
        print("Shared clip proof: original from inbox → saved chat → relaunch → \(actualDuration)s MP4, 1.2s replacement audio and matching frame; scripted model and stand-in voice.")
    }
    private func finish(_ chat: LocalChat) async throws {
        for _ in 0..<6000 {
            if !chat.running { XCTAssertNil(chat.error); return }
            try await Task.sleep(for: .milliseconds(10))
        }
        chat.stop()
        XCTFail("Chat did not finish")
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
