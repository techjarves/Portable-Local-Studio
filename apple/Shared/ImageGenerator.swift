import Foundation
import CoreML
import CoreGraphics
import ImageIO
import StableDiffusion

struct GenerationRequest: @unchecked Sendable {
    var prompt: String
    var negativePrompt: String = ""
    var steps: Int = 20
    var guidance: Float = 7
    /// nil = random
    var seed: UInt32? = nil
    /// A picture to start from (image-to-image); nil = text-to-image
    var startingImage: CGImage? = nil
    /// How far to move away from the starting image: low keeps it, high repaints it (0...1)
    var strength: Float = 0.7
}

struct GeneratedImage: Identifiable {
    let id = UUID()
    let image: CGImage
    let request: GenerationRequest
    let seed: UInt32
    let modelName: String
    let duration: TimeInterval
}

enum GeneratorError: LocalizedError {
    case noModel, cancelled, noImage, noEncoder, unreadableImage

    var errorDescription: String? {
        switch self {
        case .noModel: return String(localized: "Pick a model first.")
        case .cancelled: return String(localized: "Stopped.")
        case .noImage: return String(localized: "The model finished without an image. Try again.")
        case .noEncoder: return String(localized: "This model can't start from a picture because it has no VAEEncoder.mlmodelc. Remove the base image or pick a model that includes one.")
        case .unreadableImage: return String(localized: "That file couldn't be read as an image.")
        }
    }
}

/// Thread-safe stop flag the pipeline's progress callback reads on its background thread
private final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}

/// Carries the (non-Sendable) pipeline into the background task that uses it
private final class PipelineBox: @unchecked Sendable {
    let pipeline: StableDiffusionPipeline
    init(_ pipeline: StableDiffusionPipeline) { self.pipeline = pipeline }
}

/// Runs Core ML Stable Diffusion on the Neural Engine. One model stays loaded, so the next image starts at once.
@MainActor
final class ImageGenerator: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loading(String)
        case generating(step: Int, total: Int)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var loadedModel: StudioModel?

    private var pipeline: PipelineBox?
    private var stopFlag: StopFlag?

    /// Image-to-image needs the model's VAE encoder next to its other Core ML files
    var supportsImageToImage: Bool {
        guard let url = loadedModel?.url else { return false }
        let fm = FileManager.default
        return fm.fileExists(atPath: url.appendingPathComponent("VAEEncoder.mlmodelc").path)
            || fm.fileExists(atPath: url.appendingPathComponent("VAEEncoder.mlpackage").path)
    }

    var isBusy: Bool {
        switch phase {
        case .loading, .generating: return true
        default: return false
        }
    }

    /// iPhones and 8 GB Macs load one sub-model at a time instead of all at once
    nonisolated static var reduceMemory: Bool {
        #if os(iOS)
        return true
        #else
        return ProcessInfo.processInfo.physicalMemory <= 8 * 1024 * 1024 * 1024
        #endif
    }

    func load(_ model: StudioModel) async throws {
        if loadedModel == model, pipeline != nil { return }
        phase = .loading(model.name)
        pipeline = nil
        loadedModel = nil
        let url = model.url
        do {
            let box = try await Task.detached(priority: .userInitiated) { () throws -> PipelineBox in
                let config = MLModelConfiguration()
                config.computeUnits = .cpuAndNeuralEngine
                let pipe = try StableDiffusionPipeline(
                    resourcesAt: url,
                    controlNet: [],
                    configuration: config,
                    disableSafety: true,
                    reduceMemory: ImageGenerator.reduceMemory
                )
                try pipe.loadResources()
                return PipelineBox(pipe)
            }.value
            pipeline = box
            loadedModel = model
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
            throw error
        }
    }

    func unload() {
        pipeline?.pipeline.unloadResources()
        pipeline = nil
        loadedModel = nil
        phase = .idle
    }

    func generate(_ request: GenerationRequest) async throws -> GeneratedImage {
        guard let box = pipeline, let model = loadedModel else { throw GeneratorError.noModel }
        if request.startingImage != nil, !supportsImageToImage { throw GeneratorError.noEncoder }
        let flag = StopFlag()
        stopFlag = flag
        phase = .generating(step: 0, total: request.steps)
        let seed = request.seed ?? UInt32.random(in: 0...UInt32.max)
        let started = Date()

        do {
            let image = try await Task.detached(priority: .userInitiated) { [weak self] () throws -> CGImage in
                var config = StableDiffusionPipeline.Configuration(prompt: request.prompt)
                config.negativePrompt = request.negativePrompt
                config.stepCount = request.steps
                config.seed = seed
                config.guidanceScale = request.guidance
                config.imageCount = 1
                config.disableSafety = true
                if let start = request.startingImage {
                    config.startingImage = start
                    config.strength = min(max(request.strength, 0.05), 0.99)
                }
                // DPM++ gives clean results in 20 steps; the default PNDM over-saturates at that count
                config.schedulerType = .dpmSolverMultistepScheduler
                let images = try box.pipeline.generateImages(configuration: config) { progress in
                    let step = progress.step + 1
                    let total = progress.stepCount
                    Task { @MainActor in
                        if case .generating = self?.phase { self?.phase = .generating(step: step, total: total) }
                    }
                    return !flag.isSet
                }
                if flag.isSet { throw GeneratorError.cancelled }
                guard let first = images.first, let cgImage = first else { throw GeneratorError.noImage }
                return cgImage
            }.value
            phase = .idle
            stopFlag = nil
            return GeneratedImage(image: image, request: request, seed: seed, modelName: model.url.lastPathComponent, duration: Date().timeIntervalSince(started))
        } catch {
            stopFlag = nil
            if case GeneratorError.cancelled = error {
                phase = .idle
            } else {
                phase = .failed(error.localizedDescription)
            }
            throw error
        }
    }

    func stop() {
        stopFlag?.set()
    }
}


/// Turns a picked file or photo into the square 512x512 picture the encoder expects
enum BaseImage {
    static let side = 512

    static func load(from data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw GeneratorError.unreadableImage }
        // Thumbnail creation applies the EXIF rotation, so phone photos aren't sideways
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw GeneratorError.unreadableImage }
        return try squared(image)
    }

    static func load(from url: URL) throws -> CGImage {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try load(from: Data(contentsOf: url))
    }

    /// Center-crops to a square, then scales to side x side
    private static func squared(_ image: CGImage) throws -> CGImage {
        let edge = min(image.width, image.height)
        let crop = CGRect(x: (image.width - edge) / 2, y: (image.height - edge) / 2, width: edge, height: edge)
        guard let cropped = image.cropping(to: crop),
              let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { throw GeneratorError.unreadableImage }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let result = context.makeImage() else { throw GeneratorError.unreadableImage }
        return result
    }
}
