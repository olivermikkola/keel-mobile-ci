import XCTest
import UIKit
import SwiftUI
@testable import KeelMobile

/// Opt-in: makes a real picture with the pinned Core ML image model. Ordinary
/// CI skips it (a 1.1 GB download). It runs on the simulator's CPU with a few
/// steps, so it proves the whole path (tokenizer, text encoder, U-Net,
/// scheduler, decoder, PNG), never phone speed, heat or the Neural Engine.
final class ImageSmokeTests: XCTestCase {
    private func installedFixture() throws -> (pack: ImageModelPack, folder: URL) {
        guard let fixtures = Bundle(for: Self.self).url(forResource: "fixtures", withExtension: nil) else {
            throw XCTSkip("Opt-in image model fixture is absent")
        }
        for pack in ImageModelPack.allPacks {
            let folder = fixtures.appendingPathComponent("image").appendingPathComponent(pack.id)
            if pack.missing(in: folder).isEmpty {
                return (pack, folder)
            }
        }
        throw XCTSkip("Opt-in image model fixture is absent")
    }

    func testARealPictureComesOutOfThePinnedModel() async throws {
        let (pack, folder) = try installedFixture()
        let runtime = ImageRuntime()
        let request = try ImageRequest.arguments(["prompt": "a red fox in the snow, watercolour", "path": "fox.png"], seed: 7)
        let steps = StepLog()
        let started = Date()
        let first = try await runtime.render(for: request, modelFolder: folder, pack: pack, computeUnits: .cpuOnly, steps: 4) { step, count in
            steps.add(step, count); return true
        }
        let seconds = Date().timeIntervalSince(started)
        let data = try XCTUnwrap(first?.png)
        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        XCTAssertEqual(image.width, 512)
        XCTAssertEqual(image.height, 512)
        XCTAssertEqual(steps.values.map(\.0), [0, 1, 2, 3, 4], "Called before each step and once before decoding")
        XCTAssertTrue(steps.values.allSatisfy { $0.1 == 4 })

        // A picture, not a flat or broken frame: the pixels vary and are not all black or white.
        let stats = try Self.brightness(of: image)
        XCTAssertGreaterThan(stats.spread, 12, "\(stats)")
        XCTAssertGreaterThan(stats.mean, 15, "\(stats)")
        XCTAssertLessThan(stats.mean, 240, "\(stats)")

        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = "Generated image - 4 steps on the simulator CPU"; attachment.lifetime = .keepAlways
        add(attachment)

        if pack.engine == .lcm {
            let latent = try XCTUnwrap(first?.latent)
            XCTAssertEqual(latent.count, 65536)
            let variationSteps = StepLog()
            let next = try await runtime.render(for: request, modelFolder: folder, pack: pack, computeUnits: .cpuOnly,
                                                variation: .init(data: latent, strength: 0.5), steps: 4) { step, count in
                variationSteps.add(step, count)
                return true
            }
            let changed = try XCTUnwrap(next?.png)
            XCTAssertEqual(variationSteps.values.map(\.0), [0, 1, 2])
            XCTAssertNotEqual(changed, data)
            XCTAssertEqual(UIImage(data: changed)?.cgImage?.width, 512)
            let result = XCTAttachment(data: changed, uniformTypeIdentifier: "public.png")
            result.name = "Variation from saved latent"
            result.lifetime = .keepAlways
            add(result)
        }

        // Stopping before the first step gives nothing, and no error.
        let stopped = try await runtime.png(for: request, modelFolder: folder, pack: pack, computeUnits: .cpuOnly, steps: 4) { _, _ in false }
        XCTAssertNil(stopped)

        if #available(iOS 18, *) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            try data.write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let tiles = StepLog()
            let enhanced = try await ImageEnhancer.shared.enhance(url, allowDownload: true) { tiles.add($0, 9) }
            XCTAssertEqual(tiles.values.map(\.0), Array(1...9))
            let enlarged = try XCTUnwrap(UIImage(data: enhanced)?.cgImage)
            XCTAssertEqual(enlarged.width, 2048)
            XCTAssertEqual(enlarged.height, 2048)
            XCTAssertEqual(try Data(contentsOf: url), data)
            let after = try Self.brightness(of: enlarged)
            XCTAssertGreaterThan(after.spread, 12)
            XCTAssertEqual(after.mean, stats.mean, accuracy: 15)
            let proof = XCTAttachment(data: enhanced, uniformTypeIdentifier: "public.png")
            proof.name = "Real-ESRGAN 2048"
            proof.lifetime = .keepAlways
            add(proof)
            try await capturePreview(original: data, enhanced: enhanced)
        }

        // A smaller size is the same picture scaled down.
        let small = try ImageRuntime.png(image, side: 256)
        XCTAssertEqual(UIImage(data: small)?.cgImage?.width, 256)
        print("Image smoke: 512x512 PNG, \(data.count) bytes, 4 steps in \(Int(seconds)) s on the simulator CPU; mean brightness \(Int(stats.mean)), spread \(Int(stats.spread)).")
    }

    @available(iOS 18, *)
    @MainActor private func capturePreview(original: Data, enhanced: Data) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let gallery = ImageGallery(directory: directory)
        let item = try gallery.add(png: original, prompt: "Fox in snow", style: .photo)
        let host = UIHostingController(rootView: EnhancePreview(item: item, gallery: gallery, result: enhanced))
        let frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let window = UIWindow(frame: frame)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = frame
        host.view.layoutIfNeeded()
        let preview = UIGraphicsImageRenderer(bounds: frame).image { _ in
            host.view.drawHierarchy(in: frame, afterScreenUpdates: true)
        }
        let shot = XCTAttachment(image: preview)
        shot.name = "Enhance preview"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Mean and standard deviation of the picture's brightness, 0…255.
    private static func brightness(of image: CGImage) throws -> (mean: Double, spread: Double) {
        let width = 64, height = 64
        var pixels = [UInt8](repeating: 0, count: width * height)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let values = pixels.map(Double.init)
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        return (mean, variance.squareRoot())
    }
}

private final class StepLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [(Int, Int)] = []
    func add(_ step: Int, _ count: Int) { lock.lock(); stored.append((step, count)); lock.unlock() }
    var values: [(Int, Int)] { lock.lock(); defer { lock.unlock() }; return stored }
}
