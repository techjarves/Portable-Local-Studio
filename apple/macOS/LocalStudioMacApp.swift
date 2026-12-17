import SwiftUI
import AppKit

@main
struct LocalStudioMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var server = StudioServer()
    @StateObject private var generator = ImageGenerator()
    @StateObject private var gallery = GalleryStore()

    var body: some Scene {
        WindowGroup {
            MacRootView()
                .environmentObject(server)
                .environmentObject(generator)
                .environmentObject(gallery)
                .frame(minWidth: 900, minHeight: 620)
                .onAppear { appDelegate.server = server }
        }
        .defaultSize(width: 1280, height: 840)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Reload Studio") { NotificationCenter.default.post(name: .reloadStudio, object: nil) }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }

        Settings {
            MacSettingsView()
                .environmentObject(server)
                .frame(width: 560)
        }
    }
}

extension Notification.Name {
    static let reloadStudio = Notification.Name("reloadStudio")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var server: StudioServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        SelfTest.runIfRequested()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // Don't leave a studio server (and the models it loaded) running after quitting
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let server else { return }
            server.stopAndWait(server.runningProcess)
        }
    }
}

/// `Abo Adel --selftest-generate <model folder> <output.png> [base image]` generates one image (from the
/// base image when given) and quits.
/// Lets the native Core ML path be checked from a terminal without clicking through the UI.
enum SelfTest {
    static func runIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--selftest-generate"), args.count > index + 2 else { return }
        let modelURL = URL(fileURLWithPath: args[index + 1], isDirectory: true)
        let output = URL(fileURLWithPath: args[index + 2])
        Task { @MainActor in
            let generator = ImageGenerator()
            let gallery = GalleryStore(directory: output.deletingLastPathComponent())
            do {
                let model = StudioModel(url: modelURL, source: .studio, sizeBytes: ModelLibrary.folderSize(modelURL))
                let loadStart = Date()
                try await generator.load(model)
                print("[selftest] loaded \(model.name) in \(String(format: "%.1f", Date().timeIntervalSince(loadStart)))s")
                var request = GenerationRequest(prompt: "a peregrine falcon on a leather glove, Riyadh skyline at dusk, golden light, 85mm photo", steps: 20, guidance: 7, seed: 7)
                if args.count > index + 3 {
                    request.startingImage = try BaseImage.load(from: URL(fileURLWithPath: args[index + 3]))
                    request.strength = 0.6
                    print("[selftest] image-to-image from \(args[index + 3]) (encoder: \(generator.supportsImageToImage))")
                }
                let result = try await generator.generate(request)
                let saved = try gallery.save(result)
                try? FileManager.default.removeItem(at: output)
                try FileManager.default.copyItem(at: saved, to: output)
                print("[selftest] generated \(result.image.width)x\(result.image.height) in \(String(format: "%.1f", result.duration))s -> \(output.path)")
                exit(0)
            } catch {
                print("[selftest] FAILED: \(error)")
                exit(1)
            }
        }
    }
}
