import SwiftUI
import UniformTypeIdentifiers
import PhotosUI

/// On-device image generation with the CoreML models: pick a model, describe the image, generate.
struct CreateView: View {
    /// The studio folder on the Mac (its app/models are offered too); nil on iPhone/iPad
    var studioRoot: URL?

    @EnvironmentObject private var generator: ImageGenerator
    @EnvironmentObject private var gallery: GalleryStore

    @AppStorage("create.lastModel") private var lastModelName = ""
    @AppStorage("create.prompt") private var prompt = ""
    @AppStorage("create.negativePrompt") private var negativePrompt = "blurry, low quality, deformed, watermark, text"
    @AppStorage("create.steps") private var steps = 20
    @AppStorage("create.guidance") private var guidance = 7.0
    @State private var seedText = ""
    @AppStorage("create.strength") private var strength = 0.7
    @State private var baseImage: CGImage?
    @State private var photoItem: PhotosPickerItem?
    @State private var isPickingImageFile = false

    @State private var models: [StudioModel] = []
    @State private var latest: GeneratedImage?
    @State private var isImporting = false
    @State private var isImportingBusy = false
    @State private var errorMessage: String?
    @State private var viewing: GalleryStore.Item?

    private struct Preset: Identifiable {
        let id = UUID()
        let title: LocalizedStringKey
        let prompt: String
    }

    // Stable Diffusion 1.5 only understands English, so the presets fill in English prompts
    private let presets: [Preset] = [
        Preset(title: "Falcon over Riyadh", prompt: "a peregrine falcon on a leather glove, Riyadh skyline at dusk, golden light, 85mm photo, sharp focus"),
        Preset(title: "Old Diriyah", prompt: "historic mud-brick houses of At-Turaif Diriyah at golden hour, warm light, detailed architecture photo"),
        Preset(title: "Arabic coffee & dates", prompt: "Arabic coffee dallah with small cups and fresh dates on a wooden tray, soft window light, food photography"),
        Preset(title: "Desert camp at night", prompt: "bedouin desert camp under a starry milky way sky, campfire glow, red sand dunes, long exposure photo"),
        Preset(title: "Portrait in a shemagh", prompt: "portrait of a man wearing a red shemagh and white thobe, desert sunset, 85mm, realistic photo"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("What should we create today?")
                    .font(.largeTitle.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)

                modelRow
                promptEditor
                presetsRow
                baseImageSection
                optionsSection
                actionRow
                statusView
                if let latest { resultView(latest) }
                galleryGrid
            }
            .padding(20)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.folder, .zip], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { importModel(url) }
        }
        .fileImporter(isPresented: $isPickingImageFile, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { setBaseImage { try BaseImage.load(from: url) } }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                setBaseImage { try BaseImage.load(from: try await item.loadTransferable(type: Data.self) ?? Data()) }
                photoItem = nil
            }
        }
        .alert(String(localized: "Something went wrong"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
        .sheet(item: $viewing) { item in
            GalleryDetailView(item: item)
                .environmentObject(gallery)
        }
        .task(id: studioRoot) { await refreshModels(autoLoad: true) }
    }

    // MARK: Model

    private var modelRow: some View {
        HStack(spacing: 10) {
            Menu {
                if models.isEmpty {
                    Text("No models yet")
                }
                ForEach(models) { model in
                    Button {
                        Task { await load(model) }
                    } label: {
                        if generator.loadedModel == model {
                            Label("\(model.name) · \(model.sizeLabel)", systemImage: "checkmark")
                        } else {
                            Text(verbatim: "\(model.name) · \(model.sizeLabel)")
                        }
                    }
                }
                Divider()
                Button {
                    isImporting = true
                } label: {
                    Label("Add a model…", systemImage: "plus")
                }
                if let model = generator.loadedModel, model.canDelete {
                    Button(role: .destructive) {
                        delete(model)
                    } label: {
                        Label("Delete this model", systemImage: "trash")
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(generator.loadedModel == nil ? Color.secondary.opacity(0.5) : Color.green)
                        .frame(width: 8, height: 8)
                    if let model = generator.loadedModel {
                        Text(verbatim: model.name).lineLimit(1).truncationMode(.middle)
                    } else {
                        Text("Choose a model")
                    }
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.quaternary, in: Capsule())
            }
            .menuStyle(.borderlessButton)
            // Shrink (and truncate the name) instead of forcing the page wider than the screen
            .fixedSize(horizontal: false, vertical: true)
            .disabled(generator.isBusy || isImportingBusy)

            if isImportingBusy {
                ProgressView().controlSize(.small)
                Text("Adding the model…").foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    // MARK: Prompt

    private var promptEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Describe the image…", text: $prompt, axis: .vertical)
                .lineLimit(3...8)
                .textFieldStyle(.plain)
                .padding(14)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
                .environment(\.layoutDirection, .leftToRight)
            Text("Write the description in English for the best results.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var presetsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(presets) { preset in
                    Button {
                        prompt = preset.prompt
                    } label: {
                        Text(preset.title)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.quaternary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Base image (image-to-image)

    private var baseImageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let baseImage {
                HStack(alignment: .top, spacing: 14) {
                    Image(decorative: baseImage, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Starting from your picture").font(.subheadline.weight(.medium))
                        Text("Strength: \(strength, specifier: "%.2f")").font(.caption)
                        Slider(value: $strength, in: 0.1...0.95, step: 0.05)
                        Text("Low keeps your picture; high repaints it more.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button(role: .destructive) { self.baseImage = nil } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Remove base image"))
                }
                if generator.loadedModel != nil, !generator.supportsImageToImage {
                    Label("This model has no VAEEncoder, so it can't start from a picture.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            } else {
                HStack(spacing: 10) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Add base image", systemImage: "photo.badge.plus")
                    }
                    Button { isPickingImageFile = true } label: {
                        Label("From a file…", systemImage: "folder")
                    }
                }
                .buttonStyle(.bordered)
                Text("Optional: start from your own picture and let the model change it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func setBaseImage(_ load: @escaping () async throws -> CGImage) {
        Task {
            do { baseImage = try await load() } catch { errorMessage = error.localizedDescription }
        }
    }

    private var optionsSection: some View {
        DisclosureGroup("More options") {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Things to avoid").font(.subheadline.weight(.medium))
                    TextField("blurry, low quality…", text: $negativePrompt, axis: .vertical)
                        .lineLimit(1...3)
                        .textFieldStyle(.roundedBorder)
                        .environment(\.layoutDirection, .leftToRight)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Steps: \(steps)").font(.subheadline.weight(.medium))
                    Slider(value: Binding(get: { Double(steps) }, set: { steps = Int($0.rounded()) }), in: 10...50, step: 1)
                    Text("More steps add detail but take longer. 20 is a good start.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Guidance: \(guidance, specifier: "%.1f")").font(.subheadline.weight(.medium))
                    Slider(value: $guidance, in: 2...12, step: 0.5)
                    Text("Higher sticks closer to your description; lower is more creative.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Seed").font(.subheadline.weight(.medium))
                    TextField("Random", text: $seedText)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 180)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                    if !seedText.isEmpty {
                        Button("Random") { seedText = "" }
                    }
                }
            }
            .padding(.top, 10)
        }
    }

    // MARK: Generate

    private var canGenerate: Bool {
        generator.loadedModel != nil && !generator.isBusy && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var actionRow: some View {
        HStack {
            if case .generating = generator.phase {
                Button(role: .destructive) {
                    generator.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill").frame(minWidth: 140)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            } else {
                Button {
                    Task { await generate() }
                } label: {
                    Label("Generate", systemImage: "sparkles").frame(minWidth: 140)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canGenerate)
                .keyboardShortcut(.return, modifiers: .command)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch generator.phase {
        case .idle:
            if models.isEmpty {
                emptyModelsHint
            }
        case .loading(let name):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading \(name)…")
                }
                Text("The first load prepares the model for the Neural Engine and can take a few minutes. After that it's quick.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .generating(let step, let total):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(step), total: Double(max(total, 1)))
                Text("Step \(step) of \(total)").font(.caption).foregroundStyle(.secondary)
            }
        case .failed(let message):
            Label {
                Text(verbatim: message)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .font(.callout)
        }
    }

    private var emptyModelsHint: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No models yet").font(.headline)
            #if os(iOS)
            Text("Add a CoreML model folder or .zip (for example cyberrealistic-6bit.coreml.zip) from the Files app. You can also copy model folders into this app from Finder on your Mac.")
                .foregroundStyle(.secondary)
            #else
            Text("Add a CoreML model folder or .zip, or unzip one into the studio's app/models folder.")
                .foregroundStyle(.secondary)
            #endif
            Button {
                isImporting = true
            } label: {
                Label("Add a model…", systemImage: "plus")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
    }

    private func resultView(_ result: GeneratedImage) -> some View {
        let image = Image(decorative: result.image, scale: 1)
        return VStack(alignment: .leading, spacing: 10) {
            image
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 512)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            HStack(spacing: 12) {
                ShareLink(item: image, preview: SharePreview(Text("Generated image"), image: image)) {
                    Label("Share or save", systemImage: "square.and.arrow.up")
                }
                Button {
                    seedText = String(result.seed)
                } label: {
                    Label("Reuse seed", systemImage: "dice")
                }
                Spacer()
                Text("\(result.duration, specifier: "%.1f") s · seed \(String(result.seed))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .buttonStyle(.bordered)
        }
    }

    private var galleryGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !gallery.items.isEmpty {
                Text("Recent images").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
                    ForEach(gallery.items.prefix(60)) { item in
                        Button {
                            viewing = item
                        } label: {
                            ThumbnailView(url: item.url)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func refreshModels(autoLoad: Bool) async {
        let root = studioRoot
        models = await Task.detached { ModelLibrary.discover(studioRoot: root) }.value
        // Keep the last-used model (or the fastest one) loaded, so it's ready whenever the app is open
        guard autoLoad, generator.loadedModel == nil, !generator.isBusy else { return }
        let preferred = models.first { $0.url.lastPathComponent == lastModelName } ?? models.first
        if let preferred { await load(preferred) }
    }

    private func load(_ model: StudioModel) async {
        do {
            try await generator.load(model)
            lastModelName = model.url.lastPathComponent
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func generate() async {
        let request = GenerationRequest(
            prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines),
            negativePrompt: negativePrompt,
            steps: steps,
            guidance: Float(guidance),
            seed: UInt32(seedText.trimmingCharacters(in: .whitespaces)),
            startingImage: baseImage,
            strength: Float(strength)
        )
        do {
            let result = try await generator.generate(request)
            latest = result
            try gallery.save(result)
        } catch GeneratorError.cancelled {
            // stopped on purpose
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importModel(_ url: URL) {
        isImportingBusy = true
        Task {
            defer { isImportingBusy = false }
            do {
                let model = try await ModelLibrary.importModel(from: url)
                await refreshModels(autoLoad: false)
                await load(model)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func delete(_ model: StudioModel) {
        generator.unload()
        do {
            try ModelLibrary.delete(model)
        } catch {
            errorMessage = error.localizedDescription
        }
        Task { await refreshModels(autoLoad: false) }
    }
}

private struct ThumbnailView: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .task(id: url) {
            let url = url
            image = await Task.detached { GalleryStore.thumbnail(for: url) }.value
        }
    }
}

struct GalleryDetailView: View {
    let item: GalleryStore.Item
    @EnvironmentObject private var gallery: GalleryStore
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?

    var body: some View {
        VStack(spacing: 16) {
            if let image {
                let swiftImage = Image(decorative: image, scale: 1)
                swiftImage.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 14))
                HStack {
                    ShareLink(item: swiftImage, preview: SharePreview(Text("Generated image"), image: swiftImage)) {
                        Label("Share or save", systemImage: "square.and.arrow.up")
                    }
                    Spacer()
                    Button(role: .destructive) {
                        gallery.delete(item)
                        dismiss()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                .buttonStyle(.bordered)
            } else {
                ProgressView()
            }
        }
        .padding(20)
        .frame(minWidth: 360, minHeight: 360)
        .task {
            let url = item.url
            image = await Task.detached { GalleryStore.fullImage(at: url) }.value
        }
    }
}
