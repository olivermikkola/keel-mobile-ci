import SwiftUI
import UIKit
import PhotosUI
import os
import StableDiffusionCore
#if canImport(ImagePlayground)
import ImagePlayground
#endif
#if canImport(KeelHarness)
import KeelHarness
#endif

/// Which engine draws a picture. `photo` is Keel's on-device Core ML diffusion
/// model (DreamShaper 8 LCM, or legacy SD 2.1 until upgraded). The other three
/// are Apple's Image Playground styles on devices with Apple Intelligence.
enum ImageStyle: String, Codable, CaseIterable, Identifiable {
    case photo, animation, illustration, sketch
    var id: String { rawValue }
    var title: String {
        switch self {
        case .photo: return "Photo"
        case .animation: return "Animation"
        case .illustration: return "Illustration"
        case .sketch: return "Sketch"
        }
    }
    var engine: String { self == .photo ? "Keel · Core ML" : "Apple Image Playground" }
    var symbol: String {
        switch self {
        case .photo: return "camera.aperture"
        case .animation: return "sparkles"
        case .illustration: return "paintpalette"
        case .sketch: return "pencil.and.scribble"
        }
    }
    var requestStyle: ImageRequest.Style {
        switch self {
        case .photo: return .photo
        case .animation: return .animation
        case .illustration: return .illustration
        case .sketch: return .sketch
        }
    }
}

/// One picture made in Images.
struct StudioImage: Codable, Identifiable, Equatable {
    var id = UUID()
    let file: String
    let prompt: String
    let style: ImageStyle
    let createdAt: Date
    var recipe: PhotoRecipe?
    var parentID: UUID?
}

struct PhotoRecipe: Codable, Equatable {
    let packID: String
    let name: String
    let seed: UInt32
    let steps: Int
    let strength: Float?
}

/// Carries a prompt and optional starting image when falling back to Apple's
/// system `.imagePlaygroundSheet` (for iOS versions where programmatic
/// `ImageCreator` is unsupported or unavailable).
struct PlaygroundSheetPayload: Equatable {
    let prompt: String
    let style: ImageStyle
    let source: UIImage?
}

/// The pictures made in Images, kept apart from chat pictures (which a chat's
/// deletion prunes). Files and the list sit in Application Support, protected.
@MainActor
final class ImageGallery: ObservableObject {
    @Published private(set) var items: [StudioImage] = []
    let directory: URL
    private var listURL: URL { directory.appendingPathComponent("gallery.json") }

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ImageStudio", isDirectory: true)) {
        self.directory = directory
        if let data = try? Data(contentsOf: listURL), let saved = try? JSONDecoder().decode([StudioImage].self, from: data) {
            items = saved.filter { FileManager.default.fileExists(atPath: url($0).path) }
        }
    }

    func url(_ item: StudioImage) -> URL { directory.appendingPathComponent(item.file) }

    func latentURL(_ item: StudioImage) -> URL {
        directory.appendingPathComponent(item.id.uuidString + ".latent")
    }

    func add(png: Data, prompt: String, style: ImageStyle, recipe: PhotoRecipe? = nil,
             latent: Data? = nil, parentID: UUID? = nil) throws -> StudioImage {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var excluded = URLResourceValues(); excluded.isExcludedFromBackup = true
        try? folder.setResourceValues(excluded)
        let item = StudioImage(file: UUID().uuidString + ".png", prompt: prompt, style: style, createdAt: Date(),
                               recipe: recipe, parentID: parentID)
        try png.write(to: url(item), options: [.atomic, .completeFileProtection])
        // Preserve the finished PNG even if the optional variation data won't fit.
        try? latent?.write(to: latentURL(item), options: [.atomic, .completeFileProtection])
        items.insert(item, at: 0)
        save()
        return item
    }

    func delete(_ item: StudioImage) {
        try? FileManager.default.removeItem(at: url(item))
        try? FileManager.default.removeItem(at: latentURL(item))
        items.removeAll { $0.id == item.id }
        save()
    }

    private func save() {
        try? JSONEncoder().encode(items).write(to: listURL, options: [.atomic, .completeFileProtection])
    }
}

/// Draws one picture with the chosen engine.
@MainActor
final class ImageStudio: ObservableObject {
    @Published var phase: String?
    @Published var error: String?
    @Published private(set) var appleStyles: Set<ImageStyle> = []
    @Published var sheetFallback: PlaygroundSheetPayload?
    private let runtime = ImageRuntime()
    private var work: Task<Void, Never>?

    var busy: Bool { phase != nil }

    /// Whether this device offers Apple's styles (Apple Intelligence on).
    /// Asks the system's cheap flag only: creating Apple's `ImageCreator`
    /// starts its engine and holds memory, so it is only created when drawing.
    func checkApple(supportsSheet: Bool = false) {
        #if canImport(ImagePlayground)
        if supportsSheet {
            appleStyles = [.animation, .illustration, .sketch]
            return
        }
        if #available(iOS 18.1, *), ImagePlaygroundViewController.isAvailable {
            appleStyles = [.animation, .illustration, .sketch]
            return
        }
        #endif
        appleStyles = []
    }

    func available(_ style: ImageStyle, installedCoreML: Bool = ImageModelStore.installedFolder() != nil) -> Bool {
        style == .photo ? installedCoreML : appleStyles.contains(style)
    }

    /// Why a style cannot be used here, or nil.
    func unavailableReason(_ style: ImageStyle, installedCoreML: Bool = ImageModelStore.installedFolder() != nil) -> String? {
        if style == .photo {
            if let reason = ImageModelStore.unsupportedReason { return reason }
            let size = ByteCountFormatter.string(fromByteCount: ImageModelStore.pack.totalBytes, countStyle: .file)
            return installedCoreML ? nil : String(localized: "Download \(ImageModelStore.pack.name) (\(size)) to make photos on this \(KeelDevice.name).")
        }
        return appleStyles.contains(style) ? nil : "Apple's styles need a device with Apple Intelligence turned on."
    }

    /// Makes a picture. `source` is a starting picture (Apple styles only).
    func make(prompt: String, style: ImageStyle, source: UIImage?, chat: LocalChat, gallery: ImageGallery,
              parent: StudioImage? = nil, strength: Float? = nil, comparePackID: String? = nil,
              done: @escaping (StudioImage) -> Void) {
        guard work == nil else { return }
        let text = prompt.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !text.isEmpty, text.count <= ImageRequest.maxPromptCharacters else {
            error = ImageRequest.Problem.prompt.localizedDescription; return
        }
        guard !chat.running else { error = "Wait for the chat's reply to finish, then try again."; return }
        if case .stop = ThermalPolicy.currentDecision() {
            error = LocalModelError.thermal.localizedDescription; return
        }
        error = nil
        sheetFallback = nil
        phase = "Getting ready…"
        UIApplication.shared.isIdleTimerDisabled = true
        work = Task {
            defer { work = nil; phase = nil; UIApplication.shared.isIdleTimerDisabled = false }
            do {
                let started = Date()
                let png: Data
                var latent: Data?
                var recipe: PhotoRecipe?
                if style == .photo {
                    var variation: TextToImage.Variation?
                    if let strength {
                        guard let parent, let data = try? Data(contentsOf: gallery.latentURL(parent)) else {
                            throw ImageStudioError.message("This picture’s variation data is missing. Try Regenerate.")
                        }
                        variation = .init(data: data, strength: strength)
                    }
                    (png, latent, recipe) = try await photo(text, chat: chat, variation: variation,
                                                            originalPack: parent?.recipe?.packID,
                                                            comparePackID: comparePackID,
                                                            seed: comparePackID == nil ? nil : parent?.recipe?.seed)
                } else {
                    png = try await apple(text, style: style, source: source, chat: chat)
                }
                try Task.checkCancellation()
                PhoneMeasurements.record(.image, "\(style.rawValue) style · \(Int(Date().timeIntervalSince(started).rounded())) s · thermal \(PhoneMeasurements.thermal)")
                done(try gallery.add(png: png, prompt: text, style: style, recipe: recipe,
                                     latent: latent, parentID: parent?.id))
            } catch is CancellationError {
            } catch AppleImageGenerator.Failure.needsInteractiveSheet(let reason) {
                // Fall back to Apple's system Image Playground sheet so Apple styles still work
                // even when programmatic ImageCreator is unavailable or discontinued on this OS.
                if appleStyles.contains(style) {
                    sheetFallback = PlaygroundSheetPayload(prompt: text, style: style, source: source)
                } else {
                    self.error = reason
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func cancel(reason: String? = nil) {
        guard let work else { return }
        work.cancel()
        if let reason { error = reason }
    }

    /// Handles iOS memory warnings cleanly: first purges caches and unloads any
    /// idle chat model; only cancels an active image run if headroom is critically low.
    func handleMemoryWarning(chat: LocalChat) {
        URLCache.shared.removeAllCachedResponses()
        chat.unloadModels()
        guard busy else { return }
        #if !targetEnvironment(simulator)
        let available = os_proc_available_memory()
        if available > 0 && available < 250_000_000 {
            cancel(reason: String(localized: "Your \(KeelDevice.name) is low on memory. Image generation stopped; close other apps and try again."))
        }
        #endif
    }

    private func photo(_ prompt: String, chat: LocalChat, variation: TextToImage.Variation?,
                       originalPack: String?, comparePackID: String?, seed: UInt32?) async throws -> (Data, Data?, PhotoRecipe) {
        let selection: (pack: ImageModelPack, folder: URL)?
        if let comparePackID {
            selection = ImageModelStore.allInstalledPacks().first { $0.pack.id == comparePackID }
        } else {
            selection = ImageModelStore.installedPack()
        }
        guard let installed = selection else {
            throw ImageStudioError.message(unavailableReason(.photo, installedCoreML: false) ?? "")
        }
        if variation != nil && (installed.pack.engine != .lcm || installed.pack.id != originalPack) {
            throw ImageStudioError.message("Select the original LCM model to make a variation.")
        }
        // The chat model and the image model do not fit in memory together.
        phase = String(localized: "Making room for \(installed.pack.name)…")
        await chat.unloadModelsNow()
        URLCache.shared.removeAllCachedResponses()
        try Task.checkCancellation()

        let overallStart = Date()
        let denoisingStart = TimestampBox()
        let thermalStop = ThermalFlag()
        let request = try ImageRequest.arguments(["prompt": prompt, "path": "image.png"], seed: seed ?? UInt32.random(in: 0...UInt32.max))

        phase = "Encoding prompt…"
        let picture = try await runtime.render(
            for: request,
            modelFolder: installed.folder,
            pack: installed.pack,
            variation: variation,
            shouldContinue: {
                !Task.isCancelled && Date().timeIntervalSince(overallStart) < ImageRequest.timeLimit * 2
            },
            onStage: { stage in
                Task { @MainActor [weak self] in
                    switch stage {
                    case .encodingPrompt:
                        self?.phase = "Encoding prompt…"
                    case .loadingUnet:
                        self?.phase = "Preparing image model… The first picture can take a few minutes; later ones take seconds."
                    case .denoising:
                        self?.phase = "Drawing…"
                    case .decodingImage:
                        self?.phase = "Finishing the picture…"
                    }
                }
            }
        ) { step, count in
            if step == 0 { denoisingStart.markIfUnset() }
            switch ThermalPolicy.currentDecision(step: step) {
            case .stop:
                thermalStop.trip()
                return false
            case .throttle(let pause):
                Thread.sleep(forTimeInterval: Double(pause) / 1_000_000_000)
            case .proceed:
                break
            }
            Task { @MainActor [weak self] in
                self?.phase = step < count ? String(localized: "Drawing · step \(step + 1) of \(count)…") : "Finishing the picture…"
            }
            let elapsed = denoisingStart.elapsedSinceMark ?? Date().timeIntervalSince(overallStart)
            return !Task.isCancelled && elapsed < ImageRequest.timeLimit
        }
        guard let picture else {
            if thermalStop.tripped { throw LocalModelError.thermal }
            if Task.isCancelled { throw CancellationError() }
            throw ImageRequest.Problem.slow
        }
        let steps = Int(Float(installed.pack.defaultSteps) * (variation?.strength ?? 1))
        let recipe = PhotoRecipe(packID: installed.pack.id, name: installed.pack.name, seed: request.seed,
                                 steps: steps, strength: variation?.strength)
        return (picture.png, picture.latent, recipe)
    }

    private func apple(_ prompt: String, style: ImageStyle, source: UIImage?, chat: LocalChat) async throws -> Data {
        // Unload any resident chat LLM first so Apple's Image Playground engine has headroom.
        phase = "Making room for Image Playground…"
        await chat.unloadModelsNow()
        URLCache.shared.removeAllCachedResponses()
        try Task.checkCancellation()

        phase = "Drawing with Image Playground…"
        return try await AppleImageGenerator.generate(prompt: prompt, style: style.requestStyle, source: source?.cgImage)
    }

    private final class ThermalFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        func trip() { lock.lock(); flag = true; lock.unlock() }
        var tripped: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    }

    private final class TimestampBox: @unchecked Sendable {
        private let lock = NSLock()
        private var date: Date?
        func markIfUnset() {
            lock.lock()
            if date == nil { date = Date() }
            lock.unlock()
        }
        var elapsedSinceMark: TimeInterval? {
            lock.lock(); defer { lock.unlock() }
            return date.map { Date().timeIntervalSince($0) }
        }
    }
}

enum ImageStudioError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

/// The Images tab: describe a picture, pick a style, and see everything made,
/// here and in chats. Laid out like Apple's Image Playground.
struct ImagesView: View {
    @EnvironmentObject private var chat: LocalChat
    @EnvironmentObject private var model: ImageModelStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var gallery = ImagesView.makeGallery()

    private static func makeGallery() -> ImageGallery {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--image-iteration-fixture") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let gallery = ImageGallery(directory: folder)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let png = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).pngData { context in
                UIColor.systemTeal.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
            }
            let original = try? gallery.add(png: png, prompt: "Blue lake", style: .photo)
            _ = try? gallery.add(png: png, prompt: "Lake at sunset", style: .photo, parentID: original?.id)
            return gallery
        }
        #endif
        return ImageGallery()
    }

    @StateObject private var studio = ImageStudio()
    @AppStorage("imageStyle") private var style = ImageStyle.photo
    @AppStorage("imageStyleUserChosen") private var userChoseStyle = false
    @State private var prompt = ""
    @State private var source: UIImage?
    @State private var photoItem: PhotosPickerItem?
    @State private var opened: StudioImage?
    @State private var showPlaygroundSheet = false
    @State private var sheetPrompt = ""
    @State private var sheetStyle: ImageStyle = .illustration
    @State private var sheetSource: UIImage?
    @FocusState private var typing: Bool
    /// The Studio's Image · Video · Carousel switch; nil when shown on its own.
    var mode: Binding<StudioMode>?

    init(mode: Binding<StudioMode>? = nil) {
        self.mode = mode
    }
    /// A preset adds its look to what the user types ("product photo on a clean background…").
    @State private var presetID: String?
    private var preset: StudioPreset? { StudioPreset.with(id: presetID) }
    /// What is sent to the image model: the typed subject inside the preset, or the text as typed.
    private var finalPrompt: String {
        guard let preset else { return prompt }
        return preset.brief([preset.fields.first?.id ?? "subject": prompt]) ?? ""
    }

    private var appleSheetSupported: Bool {
        #if canImport(ImagePlayground)
        if #available(iOS 18.1, *) {
            return ImagePlaygroundViewController.isAvailable
        }
        #endif
        return false
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let mode { StudioModeBar(mode: mode, disabled: studio.busy) }
                    StudioPresetStrip(kind: .image, selected: $presetID, disabled: studio.busy) { picked in
                        guard let picked, let wanted = picked.imageStyle.flatMap(ImageStyle.init(rawValue:)),
                              studio.available(wanted, installedCoreML: model.installed) else { return }
                        style = wanted
                    }
                    card
                    if let reason = studio.unavailableReason(style, installedCoreML: model.installed) {
                        setup(reason)
                    } else if style == .photo && model.canUpgrade {
                        upgradeBanner
                    }
                    if let error = studio.error {
                        Text(AppText.local(error)).font(.footnote).foregroundStyle(.orange).accessibilityIdentifier("imageError")
                    }
                    if style != .photo && appleSheetSupported && !studio.busy {
                        Button {
                            openSystemPlayground(prompt: finalPrompt, style: style, source: source)
                        } label: {
                            Label("Open Apple Image Playground", systemImage: "sparkles.rectangle.stack")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                    }
                    gallerySection
                }.padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden).background(KeelStyle.background)
            .navigationTitle(mode == nil ? "Images" : "Studio").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(studio.busy)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { typing = false }
                }
            }
            .interactiveDismissDisabled(studio.busy)
            .onDisappear { studio.cancel() }
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--image-iteration-fixture"), prompt.isEmpty {
                    opened = gallery.items.first
                }
                #endif
                model.refreshState()
                studio.checkApple(supportsSheet: appleSheetSupported)
                if !userChoseStyle && !model.installed && !studio.appleStyles.isEmpty {
                    style = .illustration
                }
            }
            .onChange(of: photoItem) { _, item in
                Task {
                    if let data = try? await item?.loadTransferable(type: Data.self) { source = UIImage(data: data) }
                    photoItem = nil
                }
            }
            .onChange(of: studio.sheetFallback) { _, payload in
                guard let payload else { return }
                studio.sheetFallback = nil
                openSystemPlayground(prompt: payload.prompt, style: payload.style, source: payload.source)
            }
            .sheet(item: $opened) { item in
                StudioImageView(item: item, gallery: gallery, studio: studio, reuse: {
                    prompt = item.prompt
                    presetID = nil
                    style = item.style
                    userChoseStyle = true
                    source = nil
                    studio.error = nil
                    opened = nil
                    typing = true
                }, show: { opened = $0 })
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background && !showPlaygroundSheet {
                    studio.cancel(reason: "Image generation stops when you leave Keel. Try again while Keel is open.")
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                studio.handleMemoryWarning(chat: chat)
            }
            .modifier(PlaygroundSheetModifier(
                isPresented: $showPlaygroundSheet,
                prompt: sheetPrompt,
                source: sheetSource,
                onResult: { url in
                    guard let data = try? Data(contentsOf: url),
                          let uiImage = UIImage(data: data),
                          let png = uiImage.pngData() else {
                        studio.error = "Couldn't read the picture returned by Image Playground."
                        return
                    }
                    do {
                        let label = sheetPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                        let saved = try gallery.add(png: png, prompt: label.isEmpty ? "Image Playground" : label, style: sheetStyle)
                        opened = saved
                    } catch {
                        studio.error = error.localizedDescription
                    }
                }
            ))
        }
        .interactiveDismissDisabled(studio.busy)
    }

    private func openSystemPlayground(prompt text: String, style chosenStyle: ImageStyle, source image: UIImage?) {
        typing = false
        sheetPrompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        sheetStyle = chosenStyle == .photo ? .illustration : chosenStyle
        sheetSource = image
        Task {
            await chat.unloadModelsNow()
            showPlaygroundSheet = true
        }
    }

    private var card: some View {
        VStack(spacing: 16) {
            HStack {
                if style == .photo, let active = model.activePack {
                    let installedPacks = model.installedPacks
                    if installedPacks.count > 1 {
                        Menu {
                            ForEach(installedPacks, id: \.id) { option in
                                Button {
                                    model.selectPack(option.id)
                                } label: {
                                    Label {
                                        Text(option.name)
                                        Text(option.generationLabel)
                                    } icon: { Image(systemName: option.id == active.id ? "checkmark" : "cpu") }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(active.name).font(.caption.weight(.medium)).lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down").font(.caption2)
                            }
                            .foregroundStyle(.secondary)
                        }
                        .disabled(studio.busy)
                        .accessibilityIdentifier("imagePackPicker")
                    } else {
                        Text(active.name).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Menu {
                    ForEach(ImageStyle.allCases) { option in
                        Button {
                            style = option
                            userChoseStyle = true
                        } label: {
                            Label { Text(AppText.local(option.title)); Text(option.engine) } icon: { Image(systemName: style == option ? "checkmark" : option.symbol) }
                        }.accessibilityIdentifier("imageStyle-\(option.rawValue)")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(AppText.local(style.title)).font(.headline)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(KeelStyle.background.opacity(0.6), in: Capsule())
                }
                .disabled(studio.busy)
                .accessibilityIdentifier("imageStylePicker")
            }
            if let source {
                Image(uiImage: source).resizable().scaledToFill().frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(alignment: .topTrailing) {
                        Button { self.source = nil } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("Remove starting photo")
                    }
            }
            if style == .photo, let active = model.activePack {
                Text(active.generationLabel).font(.caption).foregroundStyle(.secondary)
            }
            if let preset {
                Text(AppText.local(preset.title)).font(.caption.weight(.semibold)).foregroundStyle(KeelStyle.accent)
                    .accessibilityIdentifier("imagePresetTitle")
            }
            TextField(preset?.fields.first.map { String(localized: "\(AppText.local($0.label)), e.g. \($0.placeholder)") } ?? String(localized: "Describe an image"), text: $prompt, axis: .vertical)
                .font(.title2).multilineTextAlignment(.center).lineLimit(1...5)
                .focused($typing)
                .accessibilityIdentifier("imagePrompt")
            if preset != nil, !prompt.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(finalPrompt).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .accessibilityIdentifier("imageFinalPrompt")
            }
            if let phase = studio.phase {
                HStack(spacing: 8) { ProgressView(); Text(AppText.local(phase)).font(.footnote).foregroundStyle(.secondary) }
            }
            HStack {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Image(systemName: "photo.on.rectangle").font(.title3).frame(width: 48, height: 48)
                        .background(KeelStyle.background.opacity(0.6), in: Circle())
                }
                .disabled(style == .photo || studio.busy)
                .accessibilityLabel("Start from a photo")
                Spacer()
                if studio.busy {
                    Button { studio.cancel() } label: {
                        Image(systemName: "stop.fill").frame(width: 48, height: 48)
                            .background(KeelStyle.background.opacity(0.6), in: Circle())
                    }.accessibilityLabel("Stop")
                } else {
                    Button(action: make) {
                        Image(systemName: "arrow.up").font(.title3.weight(.bold)).frame(width: 48, height: 48)
                            .foregroundStyle(canMake ? KeelStyle.background : Color.secondary)
                            .background(canMake ? KeelStyle.accent : Color.secondary.opacity(0.15), in: Circle())
                    }
                    .disabled(!canMake)
                    .accessibilityLabel("Make image")
                    .accessibilityIdentifier("makeImage")
                }
            }
            if style == .photo, source != nil {
                Text("Starting from a photo works with Apple's styles. Photo ignores it.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 300)
        .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
    }

    @ViewBuilder private var upgradeBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            let size = ByteCountFormatter.string(fromByteCount: ImageModelStore.pack.totalBytes, countStyle: .file)
            Text("A faster, sharper model is available: \(ImageModelStore.pack.name) (\(size), 8 steps). Upgrading replaces Stable Diffusion 2.1.")
                .font(.footnote).foregroundStyle(.secondary)
            if let progress = model.progress {
                ProgressView(value: progress)
                HStack {
                    Text("Downloading \(Int(progress * 100))%").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Pause") { model.pause() }
                }
            } else {
                Button("Upgrade to \(ImageModelStore.pack.name)") { model.download() }
                    .buttonStyle(.bordered)
                    .disabled(studio.busy || chat.running)
            }
            if let error = model.error { Text(AppText.local(error)).font(.caption).foregroundStyle(.orange) }
        }
    }

    @ViewBuilder private func setup(_ reason: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AppText.local(reason)).font(.footnote).foregroundStyle(.secondary)
            if style == .photo, ImageModelStore.unsupportedReason == nil {
                if let progress = model.progress {
                    ProgressView(value: progress)
                    HStack {
                        Text("Downloading \(Int(progress * 100))%").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Pause") { model.pause() }
                    }
                } else if !model.installed {
                    Button("Download image model") { model.download() }.buttonStyle(.bordered)
                        .accessibilityIdentifier("imagesDownloadModel")
                }
                if let error = model.error { Text(AppText.local(error)).font(.caption).foregroundStyle(.orange) }
            }
        }
    }

    @ViewBuilder private var gallerySection: some View {
        if !gallery.items.isEmpty || chat.tasks.contains(where: { $0.messages.contains { $0.image != nil } }) {
            Text("Your images").font(.headline)
            ImageGrid(gallery: gallery) { opened = $0 }
        }
    }

    private var canMake: Bool {
        !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !finalPrompt.isEmpty
            && studio.available(style, installedCoreML: model.installed)
            && !studio.busy
            && !chat.running
    }

    private func make() {
        typing = false
        studio.make(prompt: finalPrompt, style: style, source: style == .photo ? nil : source,
                    chat: chat, gallery: gallery) { opened = $0 }
    }
}

/// Bridges SwiftUI's iOS 18.1+ `.imagePlaygroundSheet` availability check cleanly.
private struct PlaygroundSheetModifier: ViewModifier {
    @Binding var isPresented: Bool
    let prompt: String
    let source: UIImage?
    let onResult: (URL) -> Void

    func body(content: Content) -> some View {
        #if canImport(ImagePlayground)
        if #available(iOS 18.1, *) {
            content.imagePlaygroundSheet(
                isPresented: $isPresented,
                concepts: prompt.isEmpty ? [] : [.text(prompt)],
                sourceImage: source.map { Image(uiImage: $0) },
                onCompletion: onResult
            )
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private extension ImageModelPack {
    var generationLabel: String {
        let mode = engine == .lcm ? "Fast · LCM" : "Standard · Stable Diffusion"
        return "\(mode) · \(defaultSteps) steps"
    }
}

struct StudioImageView: View {
    let item: StudioImage
    @ObservedObject var gallery: ImageGallery
    @ObservedObject var studio: ImageStudio
    let reuse: () -> Void
    let show: (StudioImage) -> Void
    @EnvironmentObject private var chat: LocalChat
    @EnvironmentObject private var model: ImageModelStore
    @Environment(\.dismiss) private var dismiss
    @State private var change = ""
    @State private var strength: Float = 0.375
    @State private var comparing = false

    private var parent: StudioImage? { gallery.items.first { $0.id == item.parentID } }

    private var canVary: Bool {
        guard let pack = model.activePack, pack.engine == .lcm,
              pack.id == item.recipe?.packID else { return false }
        return FileManager.default.fileExists(atPath: gallery.latentURL(item).path)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    let displayed = comparing ? parent ?? item : item
                    if let picture = UIImage(contentsOfFile: gallery.url(displayed).path) {
                        Image(uiImage: picture).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .accessibilityIdentifier("studioImageLarge")
                    }
                    if parent != nil {
                        Picker("Compare", selection: $comparing) {
                            Text("Original").tag(true)
                            Text("New").tag(false)
                        }.pickerStyle(.segmented)
                    }
                    if let recipe = displayed.recipe {
                        Text("\(recipe.name) · \(recipe.steps) steps · Seed \(String(recipe.seed))")
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Text(displayed.prompt).multilineTextAlignment(.center).textSelection(.enabled)
                    if let phase = studio.phase {
                        ProgressView(phase)
                        Button("Stop") { studio.cancel() }
                    }
                    if let error = studio.error { Text(AppText.local(error)).font(.footnote).foregroundStyle(.orange) }
                    if !comparing && !studio.busy {
                        HStack {
                            Button("Reuse prompt", action: reuse)
                            Button("Regenerate") { run(item.prompt) }
                                .buttonStyle(.borderedProminent)
                        }.buttonStyle(.bordered)
                        if item.style == .photo {
                            photoControls
                        } else {
                            TextField("Describe a change", text: $change, axis: .vertical)
                                .textFieldStyle(.roundedBorder).accessibilityIdentifier("describeChange")
                            Button("Apply change") {
                                run(item.prompt + ", " + change, source: UIImage(contentsOfFile: gallery.url(item).path))
                            }.disabled(change.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }.padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .background(KeelStyle.background)
            .interactiveDismissDisabled(studio.busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { dismiss() }.disabled(studio.busy)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if #available(iOS 18, *), !comparing, item.style == .photo,
                       UIImage(contentsOfFile: gallery.url(item).path)?.cgImage?.width == 512 {
                        EnhanceImageButton(item: item, gallery: gallery).disabled(studio.busy || chat.running)
                    }
                    ShareLink(item: gallery.url(comparing ? parent ?? item : item)) {
                        Image(systemName: "square.and.arrow.up")
                    }.accessibilityLabel("Share or save")
                    if !comparing {
                        Button(role: .destructive) { gallery.delete(item); dismiss() } label: {
                            Image(systemName: "trash")
                        }.accessibilityLabel("Delete image").disabled(studio.busy)
                    }
                }
            }
        }
    }

    @ViewBuilder private var photoControls: some View {
        if let pack = model.activePack {
            Text("Regenerate draws from scratch with \(pack.name).")
                .font(.footnote).foregroundStyle(.secondary)
        }
        let others = model.installedPacks.filter { $0.id != item.recipe?.packID }
        if !others.isEmpty {
            Menu {
                ForEach(others, id: \.id) { pack in
                    Button {
                        studio.make(prompt: item.prompt, style: .photo, source: nil, chat: chat, gallery: gallery,
                                    parent: item, comparePackID: pack.id, done: show)
                    } label: {
                        Text(pack.name)
                        Text(pack.generationLabel)
                    }
                }
            } label: {
                Label("Try another model", systemImage: "square.stack")
            }
            Text(item.recipe == nil ? "Uses this prompt with a new seed." :
                "Uses the same prompt and seed from scratch. Switching models can take a minute.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if canVary {
            VStack(alignment: .leading, spacing: 12) {
                Text("Start from this picture").font(.headline)
                TextField("Prompt", text: $change, axis: .vertical)
                    .lineLimit(1...5).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("variationPrompt")
                Picker("How much to change", selection: $strength) {
                    Text("Subtle").tag(Float(0.375))
                    Text("Bolder").tag(Float(0.625))
                }.pickerStyle(.segmented)
                Text("Edit the prompt or keep it. The whole picture can change.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Make variation") { run(change, strength: strength) }
                    .buttonStyle(.borderedProminent)
            }
            .padding().background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 20))
            .onAppear { if change.isEmpty { change = item.prompt } }
        } else if let recipe = item.recipe, FileManager.default.fileExists(atPath: gallery.latentURL(item).path) {
            Text("Select \(recipe.name) in Images to make a variation.").font(.footnote)
        }
    }

    private func run(_ prompt: String, source: UIImage? = nil, strength: Float? = nil) {
        studio.make(prompt: prompt, style: item.style, source: source, chat: chat, gallery: gallery,
                    parent: item, strength: strength, done: show)
    }
}

/// Pictures from Images and from chats, newest Images first. Tapping an
/// Images picture opens it; a chat picture opens Share (save to Photos is there).
struct ImageGrid: View {
    @EnvironmentObject private var chat: LocalChat
    @ObservedObject var gallery: ImageGallery
    var query: String = ""
    var open: ((StudioImage) -> Void)?

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let studioImages = needle.isEmpty ? gallery.items
            : gallery.items.filter { $0.prompt.localizedCaseInsensitiveContains(needle) }
        let chatImages = chat.tasks.flatMap { task in task.messages.compactMap(\.image).map { (task.title, $0) } }
            .filter { needle.isEmpty || $0.0.localizedCaseInsensitiveContains(needle) }
        if studioImages.isEmpty && chatImages.isEmpty && !needle.isEmpty {
            Text("No images match.").foregroundStyle(.secondary)
                .accessibilityIdentifier("libraryImagesNoMatch")
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                ForEach(studioImages) { item in
                    if let open {
                        Button { open(item) } label: { thumbnail(gallery.url(item)) }
                            .accessibilityLabel(item.prompt).accessibilityIdentifier("studioImage")
                    } else {
                        ShareLink(item: gallery.url(item)) { thumbnail(gallery.url(item)) }
                            .accessibilityLabel(item.prompt).accessibilityIdentifier("studioImage")
                    }
                }
                ForEach(chatImages, id: \.1) { title, name in
                    ShareLink(item: ImageRuntime.url(name)) { thumbnail(ImageRuntime.url(name)) }
                        .accessibilityLabel("Picture from \(title)")
                }
            }
        }
    }

    private func thumbnail(_ url: URL) -> some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: 240, height: 240)) {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
