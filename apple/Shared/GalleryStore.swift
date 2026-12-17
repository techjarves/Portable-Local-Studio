import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Saves generated images as PNG plus a JSON sidecar. On the Mac it writes into the studio's app/outputs
/// in the studio's own format, so native images also show up in the web studio's gallery.
@MainActor
final class GalleryStore: ObservableObject {
    struct Item: Identifiable, Hashable {
        let url: URL
        let date: Date
        var id: URL { url }
    }

    @Published private(set) var items: [Item] = []
    private(set) var directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? GalleryStore.defaultDirectory
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        reload()
    }

    static var defaultDirectory: URL {
        let fm = FileManager.default
        #if os(iOS)
        return fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Generated", isDirectory: true)
        #else
        return fm.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Local Studio", isDirectory: true)
        #endif
    }

    func use(directory: URL) {
        guard directory != self.directory else { return }
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        items = files
            .filter { $0.pathExtension.lowercased() == "png" }
            .map { url in
                Item(url: url, date: (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            }
            .sorted { $0.date > $1.date }
    }

    @discardableResult
    func save(_ generated: GeneratedImage) throws -> URL {
        let now = Date()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let createdAt = iso.string(from: now)
        // Same naming as the studio: output-2026-12-17T15-14-21-744Z-441935.png
        let stamp = createdAt.replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: ".", with: "-")
        let base = "output-\(stamp)-\(generated.seed % 1_000_000)"
        let pngURL = directory.appendingPathComponent(base + ".png")
        let jsonURL = directory.appendingPathComponent(base + ".json")

        guard let destination = CGImageDestinationCreateWithURL(pngURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, generated.image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }

        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.dateFormat = "h:mm:ss a"
        let metadata: [String: Any] = [
            "prompt": generated.request.prompt,
            "negativePrompt": generated.request.negativePrompt,
            "seed": Int(generated.seed),
            "steps": generated.request.steps,
            "cfgScale": Double(generated.request.guidance),
            "width": generated.image.width,
            "height": generated.image.height,
            "sampler": "dpm++2m",
            "model": generated.modelName,
            "mode": "txt2img",
            "denoisingStrength": NSNull(),
            "duration_sec": (generated.duration * 10).rounded() / 10,
            "timestamp": timeFormatter.string(from: now),
            "createdAt": createdAt,
            "image": pngURL.lastPathComponent,
            "metadata": jsonURL.lastPathComponent,
            "source": "native-app",
        ]
        let data = try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: jsonURL)
        reload()
        return pngURL
    }

    func delete(_ item: Item) {
        let fm = FileManager.default
        try? fm.removeItem(at: item.url)
        try? fm.removeItem(at: item.url.deletingPathExtension().appendingPathExtension("json"))
        reload()
    }

    /// Small decoded preview for grids (decoding full images for every cell is slow)
    nonisolated static func thumbnail(for url: URL, maxPixel: Int = 400) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    nonisolated static func fullImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
