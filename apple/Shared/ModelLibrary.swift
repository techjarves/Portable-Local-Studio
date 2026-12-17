import Foundation
import ZIPFoundation

/// A Core ML Stable Diffusion model: a folder holding TextEncoder/Unet/VAEDecoder .mlmodelc plus the
/// CLIP tokenizer files (vocab.json, merges.txt). The same folders the studio keeps in app/models.
struct StudioModel: Identifiable, Hashable {
    enum Source: String {
        case bundled   // shipped inside the app (iOS, via scripts/bundle-models.sh)
        case imported  // added by the user in this app
        case studio    // the studio's own app/models folder (Mac)
    }

    let url: URL
    let source: Source
    let sizeBytes: Int64

    var id: URL { url }

    /// "cyberrealistic-6bit.coreml" -> "Cyberrealistic 6bit"
    var name: String {
        var base = url.lastPathComponent
        for suffix in [".coreml", ".mlmodelc"] where base.lowercased().hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
        }
        let words = base.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) }

    var canDelete: Bool { source == .imported }
}

enum ModelLibraryError: LocalizedError {
    case notAModel
    case alreadyExists(String)

    var errorDescription: String? {
        switch self {
        case .notAModel:
            return String(localized: "This isn't a CoreML Stable Diffusion model. Pick a folder (or .zip) that contains TextEncoder.mlmodelc, Unet.mlmodelc, VAEDecoder.mlmodelc, vocab.json and merges.txt.")
        case .alreadyExists(let name):
            return String(localized: "You already have a model called \(name).")
        }
    }
}

enum ModelLibrary {
    /// Where models imported in this app are kept
    static var importedModelsDirectory: URL {
        let fm = FileManager.default
        #if os(iOS)
        // Documents is visible in the Files app and Finder, so model folders can also be dropped in directly
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #else
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Local Studio", isDirectory: true)
        #endif
        let dir = base.appendingPathComponent("Models", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var bundledModelsDirectory: URL? {
        Bundle.main.url(forResource: "BundledModels", withExtension: nil)
    }

    static func isCoreMLStableDiffusion(_ url: URL) -> Bool {
        let fm = FileManager.default
        func has(_ name: String) -> Bool { fm.fileExists(atPath: url.appendingPathComponent(name).path) }
        let hasUnet = has("Unet.mlmodelc") || (has("UnetChunk1.mlmodelc") && has("UnetChunk2.mlmodelc"))
        return hasUnet && has("TextEncoder.mlmodelc") && has("VAEDecoder.mlmodelc") && has("vocab.json") && has("merges.txt")
    }

    /// Every usable model, smallest (fastest) first. `studioRoot` is the studio folder on the Mac.
    static func discover(studioRoot: URL?) -> [StudioModel] {
        var models: [StudioModel] = []
        if let bundled = bundledModelsDirectory { models += modelFolders(in: bundled, source: .bundled) }
        models += modelFolders(in: importedModelsDirectory, source: .imported)
        if let studioRoot {
            models += modelFolders(in: studioRoot.appendingPathComponent("app/models", isDirectory: true), source: .studio)
        }
        var seen = Set<String>()
        return models
            .filter { seen.insert($0.url.lastPathComponent.lowercased()).inserted }
            .sorted { lhs, rhs in
                if lhs.source == .bundled, rhs.source != .bundled { return true }
                if rhs.source == .bundled, lhs.source != .bundled { return false }
                return lhs.sizeBytes < rhs.sizeBytes
            }
    }

    /// Model folders directly inside `dir`, or one level down (a zip that unpacked into a wrapper folder)
    static func modelFolders(in dir: URL, source: StudioModel.Source) -> [StudioModel] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var found: [StudioModel] = []
        for child in children where isDirectory(child) && child.lastPathComponent != "__MACOSX" {
            if isCoreMLStableDiffusion(child) {
                found.append(StudioModel(url: child, source: source, sizeBytes: folderSize(child)))
            } else if let nested = try? fm.contentsOfDirectory(at: child, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for inner in nested where isDirectory(inner) && isCoreMLStableDiffusion(inner) {
                    found.append(StudioModel(url: inner, source: source, sizeBytes: folderSize(inner)))
                }
            }
        }
        return found
    }

    /// Copies a model folder, or unpacks a .zip, into the imported models folder. Runs off the main thread.
    static func importModel(from source: URL) async throws -> StudioModel {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }

            let staging = fm.temporaryDirectory.appendingPathComponent("model-import-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: staging) }

            let modelFolder: URL
            if source.pathExtension.lowercased() == "zip" {
                try fm.unzipItem(at: source, to: staging)
                guard let found = modelFolders(in: staging, source: .imported).first?.url
                    ?? (isCoreMLStableDiffusion(staging) ? staging : nil) else {
                    throw ModelLibraryError.notAModel
                }
                modelFolder = found
            } else {
                guard isCoreMLStableDiffusion(source) else { throw ModelLibraryError.notAModel }
                modelFolder = source
            }

            var name = modelFolder.lastPathComponent
            if modelFolder == staging { name = source.deletingPathExtension().lastPathComponent }
            let destination = importedModelsDirectory.appendingPathComponent(name, isDirectory: true)
            if fm.fileExists(atPath: destination.path) { throw ModelLibraryError.alreadyExists(name) }
            if modelFolder.path.hasPrefix(staging.path) {
                try fm.moveItem(at: modelFolder, to: destination)
            } else {
                try fm.copyItem(at: modelFolder, to: destination)
            }
            // macOS zips carry resource-fork junk; it is never part of the model
            try? fm.removeItem(at: destination.appendingPathComponent(".DS_Store"))
            return StudioModel(url: destination, source: .imported, sizeBytes: folderSize(destination))
        }.value
    }

    static func delete(_ model: StudioModel) throws {
        guard model.canDelete else { return }
        try FileManager.default.removeItem(at: model.url)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    static func folderSize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
