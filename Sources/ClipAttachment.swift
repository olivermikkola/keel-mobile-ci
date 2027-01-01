import AVFoundation
import CoreTransferable
import UIKit
import UniformTypeIdentifiers

/// A bounded local clip. The model receives a chronological grid and any
/// readable captions. The original stays available for playback in the chat.
enum ClipAttachment {
    static let reactionPrompt = "Give me a quick, specific reaction to this clip. If you miss the bit, say what you picked up."

    static func load(
        from url: URL,
        hasVision: Bool,
        photoDirectory: URL? = nil,
        recognizer: (any TextRecognizer)? = nil,
        speech: (any RecordingReading)? = nil
    ) async throws -> Attachment {
        let work = Task.detached(priority: .userInitiated) { () async throws -> Attachment in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let bytes = try checkedSize(of: url)
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0 else {
                throw AttachmentError.extractionFailed("This clip could not be opened.")
            }
            guard duration <= SharedInbox.maxMovieDuration else {
                throw AttachmentError.extractionFailed("Trim the clip to 90 seconds or less.")
            }

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 720, height: 720)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
            let ocr = recognizer ?? VisionTextRecognizer()
            var frames: [UIImage] = []
            var timestamps: [String] = []
            var captions: [String] = []
            var seen = Set<String>()
            for fraction in [0.06, 0.34, 0.62, 0.9] {
                try Task.checkCancellation()
                let time = CMTime(seconds: duration * fraction, preferredTimescale: 600)
                guard let frame = try? await generator.image(at: time) else { continue }
                let image = UIImage(cgImage: frame.image)
                let stamp = String(format: "%.1fs", frame.actualTime.seconds)
                frames.append(image)
                timestamps.append(stamp)
                if let jpeg = image.jpegData(compressionQuality: 0.8),
                   let caption = try? await ocr.recognizeText(from: jpeg),
                   seen.insert(caption).inserted {
                    captions.append("[\(stamp)] \(caption.prefix(600))")
                }
            }
            try Task.checkCancellation()
            guard !frames.isEmpty else {
                throw AttachmentError.extractionFailed("Keel couldn’t read frames from this clip.")
            }
            let evidence = hasVision ? "Sampled frames in reading order: \(timestamps.joined(separator: ", "))."
                : captions.isEmpty ? "No readable on-screen text. A vision model is needed to describe the footage."
                : "Only on-screen text is available."
            let spoken = try await speechText(in: asset, url: url, with: speech)
            let captionText = captions.isEmpty ? "" : "\nOn-screen text:\n" + captions.joined(separator: "\n")
            let description = "Clip (\(String(format: "%.1f", duration))s). \(evidence) \(spoken)\(captionText)"
            let filename = url.lastPathComponent
            let id = UUID()
            let folder = storageDirectory(photoDirectory)
            let original = clipURL(id: id, filename: filename, directory: photoDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var privateFolder = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try privateFolder.setResourceValues(values)
            do {
                try FileManager.default.copyItem(at: url, to: original)
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: original.path)
                let photo = hasVision ? try PhotoAttachment.make(
                    grid(frames), filename: filename, directory: photoDirectory, description: description
                ) : nil
                return Attachment(id: id, filename: filename, mimeType: "video/" + url.pathExtension.lowercased(),
                                  extractedText: description, byteSize: bytes, source: .video, imageID: photo?.imageID)
            } catch {
                try? FileManager.default.removeItem(at: original)
                throw error
            }
        }
        // Speech can take a while, so Cancel has to reach it.
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    /// What is said in the clip. A clip without readable speech is still useful,
    /// so a failure here is noted instead of refusing the clip.
    private static func speechText(in asset: AVURLAsset, url: URL, with reader: (any RecordingReading)?) async throws -> String {
        guard let reader else { return "Audio was not analyzed." }
        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else { return "The clip has no sound." }
        do {
            let heard = try await reader.read(url) { _ in }
            return "Speech in the clip (\(heard.language), recognised on this device, so some words may be wrong):\n"
                + Transcript.body(heard.words, missed: heard.missed, limit: 4_000)
        } catch is CancellationError {
            throw CancellationError()
        } catch RecordingError.noSpeech {
            return "No speech was heard in the clip."
        } catch {
            try Task.checkCancellation()
            return "Its speech was not transcribed: \(error.localizedDescription)"
        }
    }

    private static func grid(_ frames: [UIImage]) -> Data {
        let edge = CGFloat(AttachmentLimits.maxImageDimension)
        let cell = edge / 2
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: edge, height: edge), format: format)
        return renderer.jpegData(withCompressionQuality: 0.85) { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: edge, height: edge))
            for (index, frame) in frames.enumerated() {
                let scale = min(cell / frame.size.width, cell / frame.size.height)
                let width = frame.size.width * scale
                let height = frame.size.height * scale
                let x = CGFloat(index % 2) * cell + (cell - width) / 2
                let y = CGFloat(index / 2) * cell + (cell - height) / 2
                frame.draw(in: CGRect(x: x, y: y, width: width, height: height))
            }
        }
    }

    static func checkedSize(of url: URL) throws -> Int {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let bytes = values.fileSize, bytes > 0 else {
            throw AttachmentError.emptyFile
        }
        guard bytes <= SharedInbox.maxFileBytes else {
            throw AttachmentError.fileTooLarge(bytes: bytes, limit: SharedInbox.maxFileBytes)
        }
        return bytes
    }

    private static func storageDirectory(_ photoDirectory: URL?) -> URL {
        (photoDirectory ?? PhotoAttachment.storageDirectory).appendingPathComponent("Clips", isDirectory: true)
    }

    static func clipURL(for attachment: Attachment) -> URL {
        clipURL(id: attachment.id, filename: attachment.filename, directory: nil)
    }

    private static func clipURL(id: UUID, filename: String, directory: URL?) -> URL {
        storageDirectory(directory).appendingPathComponent(id.uuidString)
            .appendingPathExtension((filename as NSString).pathExtension.lowercased())
    }

    static func discard(_ attachments: [Attachment], retaining: Set<UUID>) {
        for attachment in attachments where attachment.source == .video && !retaining.contains(attachment.id) {
            try? FileManager.default.removeItem(at: clipURL(for: attachment))
        }
    }
}

/// Photos owns the received file after the transfer callback returns.
struct PickedClip: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let source = received.file
            _ = try ClipAttachment.checkedSize(of: source)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(source.lastPathComponent)
            do {
                try FileManager.default.copyItem(at: source, to: destination)
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)
                return Self(url: destination)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }
    }
}
