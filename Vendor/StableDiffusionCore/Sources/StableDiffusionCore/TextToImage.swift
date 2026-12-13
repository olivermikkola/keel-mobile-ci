import CoreGraphics
import CoreML
import Foundation

/// One image from one text prompt, with a Stable Diffusion 1.x / 2.x or LCM
/// Core ML model folder (TextEncoder, Unet or its two chunks, VAEDecoder,
/// vocab.json, merges.txt). Built from Apple's parts in this module: encode
/// the prompt and negative prompt, start from seeded noise, let the U-Net
/// predict the noise step by step with classifier-free guidance, then decode
/// to pixels.
///
/// Each model is loaded when it is first needed and unloaded as soon as its
/// part is done, so only one is in memory at a time.
@available(iOS 17.0, macOS 14.0, *)
public struct TextToImage {
    public enum Problem: Error, Equatable {
        /// The folder lacks one of the model's files.
        case missing(String)
        case incompatibleVariation
    }

    public enum Mode: String, Equatable, Sendable {
        /// Standard SD 1.x / 2.x using DPM-Solver++ with Karras sigmas.
        case standard
        /// Latent Consistency Model (e.g. DreamShaper 8 LCM) using LCMScheduler.
        case lcm
    }

    public struct Variation: Sendable {
        public let data: Data
        public let strength: Float

        public init(data: Data, strength: Float) {
            self.data = data
            self.strength = strength
        }
    }

    public enum Stage: Equatable, Sendable {
        case encodingPrompt
        case loadingUnet
        case denoising
        case decodingImage
    }

    let textEncoder: TextEncoder
    let unet: Unet
    let decoder: Decoder

    /// The files a model folder must hold, for a clear error before loading.
    public static let requiredNames = ["TextEncoder.mlmodelc", "VAEDecoder.mlmodelc", "vocab.json", "merges.txt"]

    public init(resourcesAt base: URL, computeUnits: MLComputeUnits, padToken: String? = nil) throws {
        let files = FileManager.default
        for name in Self.requiredNames where !files.fileExists(atPath: base.appending(path: name).path) {
            throw Problem.missing(name)
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        let resolvedPadToken = padToken ?? Self.detectedPadToken(in: base)
        let tokenizer = try BPETokenizer(
            mergesAt: base.appending(path: "merges.txt"),
            vocabularyAt: base.appending(path: "vocab.json"),
            padToken: resolvedPadToken
        )
        textEncoder = TextEncoder(tokenizer: tokenizer, modelAt: base.appending(path: "TextEncoder.mlmodelc"), configuration: configuration)
        let chunks = [base.appending(path: "UnetChunk1.mlmodelc"), base.appending(path: "UnetChunk2.mlmodelc")]
        if chunks.allSatisfy({ files.fileExists(atPath: $0.path) }) {
            unet = Unet(chunksAt: chunks, configuration: configuration)
        } else {
            guard files.fileExists(atPath: base.appending(path: "Unet.mlmodelc").path) else { throw Problem.missing("Unet.mlmodelc") }
            unet = Unet(modelAt: base.appending(path: "Unet.mlmodelc"), configuration: configuration)
        }
        decoder = Decoder(modelAt: base.appending(path: "VAEDecoder.mlmodelc"), configuration: configuration)
    }

    /// Detects whether a compiled TextEncoder is OpenCLIP (SD 2.x, 1024-wide hidden
    /// state, which pads with `"!"` = token ID 0) vs OpenAI CLIP (SD 1.x, 768-wide,
    /// which pads with `"<|endoftext|>"` = token ID 49407) by inspecting its tiny
    /// `metadata.json` without loading weights into RAM.
    static func detectedPadToken(in base: URL) -> String {
        let metadataURL = base.appending(path: "TextEncoder.mlmodelc/metadata.json")
        guard let data = try? Data(contentsOf: metadataURL),
              let text = String(data: data, encoding: .utf8) else {
            return "<|endoftext|>"
        }
        if text.contains("[1, 77, 1024]") || text.contains("77 × 1024") {
            return "!"
        }
        return "<|endoftext|>"
    }

    /// Frees every model. Safe to call at any time.
    public func unload() {
        textEncoder.unloadResources()
        unet.unloadResources()
        decoder.unloadResources()
    }

    /// Makes the image. `progress(step, of)` is called before each step and
    /// stops the run by returning false; the result is then nil.
    public func generate(
        prompt: String,
        negativePrompt: String = "",
        mode: Mode = .standard,
        steps: Int = 20,
        guidance: Float = 7.5,
        seed: UInt32,
        variation: Variation? = nil,
        saveLatent: (Data) -> Void = { _ in },
        shouldContinue: () -> Bool = { true },
        onStage: (Stage) -> Void = { _ in },
        progress: (Int, Int) -> Bool = { _, _ in true }
    ) throws -> CGImage? {
        defer { unload() }
        guard shouldContinue() else { return nil }

        onStage(.encodingPrompt)
        // The prompt and negative prompt, side by side, in the layout the U-Net reads.
        let wanted = try textEncoder.encode(prompt)
        guard shouldContinue() else { return nil }
        let unwanted = try textEncoder.encode(negativePrompt)
        textEncoder.unloadResources()
        guard shouldContinue() else { return nil }

        let hiddenStates = Self.hiddenStates(MLShapedArray<Float32>(concatenating: [unwanted, wanted], alongAxis: 0))

        onStage(.loadingUnet)
        let scheduler: any Scheduler
        switch mode {
        case .lcm:
            scheduler = LCMScheduler(stepCount: steps, seed: seed)
        case .standard:
            scheduler = DPMSolverMultistepScheduler(stepCount: steps, timeStepSpacing: .karras)
        }

        var shape = try unet.sampleShape()
        guard shouldContinue() else { return nil }

        let batched = shape[0] >= 2
        shape[0] = 1
        var random = NumPyRandomSource(seed: seed)
        var latent = MLShapedArray<Float32>(converting: random.normalShapedArray(shape, mean: 0, stdev: Double(scheduler.initNoiseSigma)))
        // The decoder consumes the clean latent directly. Reuse it without
        // a lossy PNG round trip or loading a second Core ML model.
        if let variation {
            guard mode == .lcm, shape == [1, 4, 64, 64],
                  variation.data.count == 16384 * MemoryLayout<Float>.size,
                  (0...1).contains(variation.strength),
                  Float(scheduler.inferenceStepCount) * variation.strength >= 1
            else { throw Problem.incompatibleVariation }
            var values = [Float](repeating: 0, count: 16384)
            _ = values.withUnsafeMutableBytes { variation.data.copyBytes(to: $0) }
            guard values.allSatisfy({ $0.isFinite }) else { throw Problem.incompatibleVariation }
            let original = MLShapedArray<Float>(scalars: values, shape: shape)
            latent = scheduler.addNoise(originalSample: original, noise: [latent], strength: variation.strength)[0]
        }
        var denoised = latent

        onStage(.denoising)
        let timeSteps = scheduler.calculateTimesteps(strength: variation?.strength)
        for (index, timeStep) in timeSteps.enumerated() {
            guard progress(index, timeSteps.count) else { return nil }
            let both: MLShapedArray<Float32>
            if batched {
                // The model takes the negative-prompt and prompt cases in one call.
                both = try unet.predictNoise(latents: [MLShapedArray<Float32>(concatenating: [latent, latent], alongAxis: 0)],
                                             timeStep: timeStep, hiddenStates: hiddenStates)[0]
            } else {
                let without = try unet.predictNoise(latents: [latent], timeStep: timeStep, hiddenStates: Self.row(0, of: hiddenStates))[0]
                let with = try unet.predictNoise(latents: [latent], timeStep: timeStep, hiddenStates: Self.row(1, of: hiddenStates))[0]
                both = MLShapedArray<Float32>(concatenating: [without, with], alongAxis: 0)
            }
            latent = scheduler.step(output: Self.guided(both, scale: guidance), timeStep: timeStep, sample: latent)
            denoised = scheduler.modelOutputs.last ?? latent
        }
        unet.unloadResources()

        onStage(.decodingImage)
        guard progress(timeSteps.count, timeSteps.count) else { return nil }
        if mode == .lcm, shape == [1, 4, 64, 64] {
            saveLatent(denoised.scalars.withUnsafeBytes { Data($0) })
        }
        return try decoder.decode([denoised], scaleFactor: 0.18215).first
    }

    /// From [2, 77, width] to [2, width, 1, 77].
    static func hiddenStates(_ embedding: MLShapedArray<Float32>) -> MLShapedArray<Float32> {
        let from = embedding.shape
        var states = MLShapedArray<Float32>(repeating: 0, shape: [from[0], from[2], 1, from[1]])
        for batch in 0..<from[0] {
            for token in 0..<from[1] {
                for value in 0..<from[2] {
                    states[scalarAt: batch, value, 0, token] = embedding[scalarAt: batch, token, value]
                }
            }
        }
        return states
    }

    /// One of the two rows of the hidden states, still with a batch dimension.
    static func row(_ index: Int, of states: MLShapedArray<Float32>) -> MLShapedArray<Float32> {
        let one = MLShapedArray<Float32>(converting: states[index])
        return MLShapedArray<Float32>(scalars: one.scalars, shape: [1] + one.shape)
    }

    /// Classifier-free guidance: unconditional + scale × (conditional − unconditional).
    static func guided(_ noise: MLShapedArray<Float32>, scale: Float) -> MLShapedArray<Float32> {
        var shape = noise.shape
        shape[0] = 1
        let values = noise.scalars
        let half = values.count / 2
        var result = [Float32](repeating: 0, count: half)
        for index in 0..<half {
            result[index] = values[index] + scale * (values[half + index] - values[index])
        }
        return MLShapedArray<Float32>(scalars: result, shape: shape)
    }
}
