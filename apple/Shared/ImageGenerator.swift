import Foundation
import CoreML
import CoreGraphics
import StableDiffusion

struct GenerationRequest: Sendable {
    var prompt: String
    var negativePrompt: String = ""
    var steps: Int = 20
    var guidance: Float = 7
    /// nil = random
    var seed: UInt32? = nil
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
    case noModel, cancelled, noImage

    var errorDescription: String? {
        switch self {
        case .noModel: return String(localized: "Pick a model first.")
        case .cancelled: return String(localized: "Stopped.")
        case .noImage: return String(localized: "The model finished without an image. Try again.")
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
