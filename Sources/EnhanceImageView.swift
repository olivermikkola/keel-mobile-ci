import SwiftUI

@available(iOS 18, *)
struct EnhanceImageButton: View {
    let item: StudioImage
    @ObservedObject var gallery: ImageGallery
    @EnvironmentObject private var chat: LocalChat
    @State private var presented = false

    var body: some View {
        Button("Enhance") { presented = true }
            .accessibilityIdentifier("enhanceImage")
            .sheet(isPresented: $presented) {
                EnhancePreview(item: item, gallery: gallery) {
                    await chat.unloadModelsNow()
                }
            }
    }
}

@available(iOS 18, *)
struct EnhancePreview: View {
    let item: StudioImage
    @ObservedObject var gallery: ImageGallery
    let beforeEnhance: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var result: Data?
    @State private var original = false
    @State private var running = false
    @State private var completed = 0
    @State private var error: String?
    @State private var cached = ImageEnhancer.cached

    init(item: StudioImage, gallery: ImageGallery, result: Data? = nil, beforeEnhance: @escaping () async -> Void = {}) {
        self.item = item
        self.gallery = gallery
        self.beforeEnhance = beforeEnhance
        _result = State(initialValue: result)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    let source = UIImage(contentsOfFile: gallery.url(item).path)
                    let preview = original ? source : result.flatMap { UIImage(data: $0) } ?? source
                    if let preview {
                        Image(uiImage: preview).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 22))
                    }
                    if let result {
                        Picker("Compare", selection: $original) {
                            Text("Original · 512").tag(true)
                            Text("Enhanced · 2048").tag(false)
                        }.pickerStyle(.segmented)
                        Button("Save enhanced copy") {
                            do {
                                _ = try gallery.add(png: result, prompt: item.prompt, style: item.style)
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }.buttonStyle(.borderedProminent)
                    } else if running {
                        ProgressView(value: Double(completed), total: 9) {
                            Text(completed == 0 ? "Preparing Real-ESRGAN…" : "Enhancing · \(completed) of 9")
                        }
                        Button("Stop") { running = false }
                    } else {
                        Text("Enlarge to 2048 × 2048 on this device. AI can invent details. Compare before saving a separate copy.")
                        Button(cached ? "Enhance on device" : "Download model (2.3 MB) and enhance") {
                            error = nil
                            completed = 0
                            running = true
                        }.buttonStyle(.borderedProminent)
                        Text("Real-ESRGAN x4v3 · Core ML by LocalMuse. The model comes from Hugging Face. Your picture stays here.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let error { Text(AppText.local(error)).font(.footnote).foregroundStyle(.orange) }
                }.padding()
            }
            .navigationTitle("Enhance").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(running)
                }
            }
            .interactiveDismissDisabled(running)
        }
        .onAppear { cached = ImageEnhancer.cached }
        .onChange(of: phase) { _, value in
            if value == .background && running {
                running = false
                error = "Keep Keel open while enhancing. Your original is safe."
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            if running {
                running = false
                error = String(localized: "Your \(KeelDevice.name) ran low on memory while enhancing. Your original is safe.")
            }
        }
        .task(id: running) {
            guard running else { return }
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                cached = ImageEnhancer.cached
                running = false
            }
            await beforeEnhance()
            URLCache.shared.removeAllCachedResponses()
            do {
                let png = try await ImageEnhancer.shared.enhance(gallery.url(item), allowDownload: true) { step in
                    Task { @MainActor in completed = step }
                }
                try Task.checkCancellation()
                result = png
            } catch {
                if Task.isCancelled { return }
                self.error = error.localizedDescription
            }
        }
    }
}
