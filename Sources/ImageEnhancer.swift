import CoreML
import CryptoKit
import UIKit
#if canImport(KeelHarness)
import KeelHarness
#endif

/// Runs one tile at a time. Only the pinned weights cross the network.
@available(iOS 18, *)
actor ImageEnhancer {
    static let shared = ImageEnhancer()
    private static let digest = "5a59e554794371b95fe61274b8a2040f1b3e274479abf15595dcdad0535afad4"
    private static let remote = "https://huggingface.co/LocalMuseAI/coreml-realesrgan-x4plus/resolve/4f6c21f7c431ae4e52ae45d11d6195fd96d93fcc/RealESRGAN-x4v3.mlpackage.zip"
    private static var archiveDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL.cachesDirectory
        return base.appendingPathComponent("KeelEnhancer", isDirectory: true)
    }
    private static var archive: URL {
        archiveDirectory.appendingPathComponent(digest + ".zip")
    }
    static var cached: Bool { FileManager.default.fileExists(atPath: archive.path) }

    enum Failure: LocalizedError {
        case invalid, picture, download
        var errorDescription: String? {
            switch self {
            case .invalid: return "The enhancement model returned an unexpected result."
            case .picture: return "Choose a 512 × 512 picture from Images."
            case .download: return "The enhancement model could not be verified. Try downloading it again."
            }
        }
    }

    private func compile(allowDownload: Bool) async throws -> URL {
        let files = FileManager.default
        if !Self.cached {
            guard allowDownload, let url = URL(string: Self.remote) else { throw Failure.download }
            let (temp, response) = try await URLSession.shared.download(for: URLRequest(url: url, timeoutInterval: 60))
            defer { try? files.removeItem(at: temp) }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  Self.verified(temp) else { throw Failure.download }
            try Task.checkCancellation()
            var dir = Self.archiveDirectory
            try files.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
            try? files.removeItem(at: Self.archive)
            try files.moveItem(at: temp, to: Self.archive)
        }
        guard Self.verified(Self.archive) else {
            try? files.removeItem(at: Self.archive)
            throw Failure.download
        }
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let entries = try ZipArchiveReader.listEntries(at: Self.archive, maxEntries: 12, maxTotalBytes: 3_000_000)
        for entry in entries where !entry.isDirectory {
            try Task.checkCancellation()
            let target = root.appendingPathComponent(entry.path)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            var bytes = Data()
            try ZipArchiveReader.extractEntry(entry, from: Self.archive, maxBytes: entry.uncompressedSize) {
                bytes.append(contentsOf: $0)
            }
            try bytes.write(to: target)
        }
        return try await MLModel.compileModel(at: root.appendingPathComponent("RealESRGAN-x4v3.mlpackage"))
    }

    private static func verified(_ url: URL) -> Bool {
        guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == 2_286_340,
              let data = try? Data(contentsOf: url) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == digest
    }

    func enhance(_ url: URL, allowDownload: Bool, progress: @Sendable (Int) -> Void) async throws -> Data {
        guard let image = UIImage(contentsOfFile: url.path)?.cgImage,
              image.width == 512, image.height == 512 else { throw Failure.picture }
        if case .stop = ThermalPolicy.currentDecision() { throw LocalModelError.thermal }
        let compiled = try await compile(allowDownload: allowDownload)
        defer { try? FileManager.default.removeItem(at: compiled) }
        try Task.checkCancellation()
        let config = MLModelConfiguration()
        config.computeUnits = ImageRuntime.preferredUnits
        let model = try MLModel(contentsOf: compiled, configuration: config)
        try Task.checkCancellation()
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let source = CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8,
                                     bytesPerRow: 2048, space: space, bitmapInfo: info),
              let destination = CGContext(data: nil, width: 2048, height: 2048, bitsPerComponent: 8,
                                          bytesPerRow: 8192, space: space, bitmapInfo: info),
              let src = source.data?.assumingMemoryBound(to: UInt8.self),
              let dst = destination.data?.assumingMemoryBound(to: UInt8.self) else { throw Failure.picture }
        source.draw(image, in: CGRect(x: 0, y: 0, width: 512, height: 512))
        defer { withExtendedLifetime(source) {} }
        for (index, tile) in EnhancementTile.all.enumerated() {
            try Task.checkCancellation()
            switch ThermalPolicy.currentDecision(step: index) {
            case .stop: throw LocalModelError.thermal
            case .throttle(let pause): try await Task.sleep(nanoseconds: pause)
            case .proceed: break
            }
            try autoreleasepool {
                try Self.process(tile, model: model, src: src, dst: dst)
            }
            progress(index + 1)
        }
        try Task.checkCancellation()
        guard let result = destination.makeImage(), let png = UIImage(cgImage: result).pngData() else {
            throw Failure.picture
        }
        return png
    }

    private static func process(_ tile: EnhancementTile, model: MLModel,
                                src: UnsafePointer<UInt8>, dst: UnsafeMutablePointer<UInt8>) throws {
        let input = try MLMultiArray(shape: [1, 3, 256, 256], dataType: .float16)
        let pixels = input.dataPointer.assumingMemoryBound(to: Float16.self)
        for c in 0..<3 {
            for y in 0..<256 {
                let base = ((tile.y + y) * 512 + tile.x) * 4 + c
                for x in 0..<256 {
                    pixels[(c * 256 + y) * 256 + x] = Float16(src[base + 4 * x]) / 255
                }
            }
        }
        let features = try MLDictionaryFeatureProvider(dictionary: ["input": MLFeatureValue(multiArray: input)])
        let prediction = try model.prediction(from: features)
        guard let output = prediction.featureValue(for: "output")?.multiArrayValue,
              output.shape == [1, 3, 1024, 1024], output.dataType == .float16 else { throw Failure.invalid }
        let values = output.dataPointer.assumingMemoryBound(to: Float16.self)
        let strides = output.strides.map(\.intValue)
        defer { withExtendedLifetime(output) {} }
        for c in 0..<3 {
            for y in tile.rows {
                let offset = c * strides[1] + y * strides[2]
                let base = ((tile.y * 4 + y) * 2048 + tile.x * 4) * 4 + c
                for x in tile.columns {
                    let v = Float(values[offset + x * strides[3]])
                    guard v.isFinite else { throw Failure.invalid }
                    dst[base + 4 * x] = UInt8((max(0, min(1, v)) * 255).rounded())
                }
            }
        }
    }
}
