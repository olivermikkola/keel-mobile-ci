import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Send to Keel" in other apps' share sheets. Saves what was shared in the
/// App Group (`SharedInbox`) for Keel to pick up when it opens.
/// Photos can go to Videos or Carousels; links, text and a file start a new chat.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        model.finish = { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        let host = UIHostingController(rootView: ShareSheet(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        Task { await model.load(providers) }
    }

}

@MainActor
final class ShareModel: ObservableObject {
    enum State: Equatable { case loading, ready, saved, failed(String) }

    @Published var state = State.loading
    @Published private(set) var photos: [Data] = []
    @Published private(set) var text: String?
    @Published private(set) var url: String?
    @Published private(set) var file: (name: String, data: Data)?
    var finish: () -> Void = {}

    var hasMovie: Bool { file.map { SharedInbox.isMovieFilename($0.name) } ?? false }
    var hasSocialLink: Bool { SharedItem(action: .chat, text: text, url: url).socialVideoURL != nil }


    var summary: String {
        var parts: [String] = []
        if !photos.isEmpty { parts.append("\(photos.count) photo\(photos.count == 1 ? "" : "s")") }
        if let url { parts.append(URL(string: url)?.host ?? url) }
        if let file { parts.append(file.name) }
        if let text, url == nil || !text.contains(url ?? "") { parts.append("“\(text.prefix(80))”") }
        return parts.joined(separator: " · ")
    }

    func load(_ providers: [NSItemProvider]) async {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                guard let identifier = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .movie) == true }),
                      let type = UTType(identifier), let movie = await Self.file(provider, type: type),
                      SharedInbox.isMovieFilename(movie.name) else {
                    state = .failed("Use an MP4, MOV or M4V clip up to 32 MB.")
                    return
                }
                file = movie
                continue
            }
            if photos.count < SharedInbox.maxPhotos, provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
               let data = await Self.data(provider, UTType.image) {
                photos.append(data)
            } else if url == nil, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                      let link = await Self.url(provider), !link.isFileURL {
                if let scheme = link.scheme?.lowercased(), scheme == "http" || scheme == "https" { url = link.absoluteString }
            } else if file == nil, provider.hasItemConformingToTypeIdentifier(UTType.commaSeparatedText.identifier),
                      let loaded = await Self.file(provider, type: .commaSeparatedText) {
                file = loaded
            } else if file == nil, provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) || provider.hasItemConformingToTypeIdentifier(UTType.data.identifier),
                      !provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                      let loaded = await Self.file(provider) {
                file = loaded
            } else if text == nil, provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                      let words = await Self.text(provider) {
                text = String(words.prefix(16_000))
            }
        }
        state = photos.isEmpty && url == nil && text == nil && file == nil
            ? .failed("Keel can take links, text, up to \(SharedInbox.maxPhotos) photos or one file up to 32 MB.")
            : .ready
    }

    /// Saves the share; `action` picks where Keel opens it.
    func send(_ action: SharedItem.Action) {
        guard state == .ready else { return }
        guard let root = SharedInbox.root() else {
            state = .failed("Keel's shared folder is missing. Reinstall Keel and try again.")
            return
        }
        var item = SharedItem(action: action, text: text, url: url)
        do {
            let folder = try SharedInbox.prepare(item.id, in: root)
            for (index, data) in photos.enumerated() {
                let name = "photo-\(index + 1).jpg"
                try data.write(to: folder.appendingPathComponent(name), options: .completeFileProtectionUntilFirstUserAuthentication)
                item.photos.append(name)
            }
            if let file {
                let name = (file.name as NSString).lastPathComponent
                try file.data.write(to: folder.appendingPathComponent(name), options: .completeFileProtectionUntilFirstUserAuthentication)
                item.files.append(name)
            }
            try SharedInbox.save(item, in: root)
            state = .saved
        } catch {
            SharedInbox.remove(item.id, in: root)
            state = .failed("Keel could not save this: \(error.localizedDescription)")
        }
    }

    private static func data(_ provider: NSItemProvider, _ type: UTType) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                continuation.resume(returning: data.flatMap { $0.count <= SharedInbox.maxFileBytes ? $0 : nil })
            }
        }
    }

    private static func url(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }

    private static func text(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: String.self) { text, _ in
                let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                continuation.resume(returning: trimmed.isEmpty ? nil : trimmed)
            }
        }
    }

    private static func file(_ provider: NSItemProvider, type: UTType = .data) async -> (name: String, data: Data)? {
        await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                // The file is only there until this returns: read it now.
                guard let url, let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                      size <= SharedInbox.maxFileBytes, let data = try? Data(contentsOf: url) else {
                    continuation.resume(returning: nil); return
                }
                continuation.resume(returning: (provider.suggestedName.map { name in
                    url.pathExtension.isEmpty || name.hasSuffix(url.pathExtension) ? name : "\(name).\(url.pathExtension)"
                } ?? url.lastPathComponent, data))
            }
        }
    }
}

private struct ShareSheet: View {
    @ObservedObject var model: ShareModel
    private let jade = Color(red: 0.21, green: 0.70, blue: 0.58)
    private let ink = Color(red: 0.04, green: 0.07, blue: 0.07)

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                switch model.state {
                case .loading:
                    ProgressView("Reading…").frame(maxWidth: .infinity)
                case .failed(let message):
                    Text(message).foregroundStyle(.secondary)
                case .saved:
                    Label("Saved to Keel", systemImage: "checkmark.circle")
                        .font(.headline)
                    Text("Open Keel to continue with what you shared.")
                        .foregroundStyle(.secondary)
                    button("Done", "checkmark") { model.finish() }
                case .ready:
                    Text(model.summary).font(.headline).lineLimit(3)
                    Text("This saves a copy on your device for when you open Keel.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !model.photos.isEmpty && !model.hasMovie {
                        button("Make a video", "film") { model.send(.video) }
                            .accessibilityIdentifier("shareMakeVideo")
                        button("Make a carousel", "square.stack") { model.send(.carousel) }
                            .accessibilityIdentifier("shareMakeCarousel")
                    }
                    button(chatLabel, "bubble.left") { model.send(.chat) }
                        .accessibilityIdentifier("shareNewChat")
                }
                Spacer()
            }
            .padding(20)
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Send to Keel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.state != .saved {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.finish() } }
                }
            }
        }
    }

    private var chatLabel: String {
        if model.hasMovie { return "Discuss clip" }
        if model.hasSocialLink { return "Send video link" }
        return model.photos.count > 1 ? "Ask in a new chat (first photo)" : "Ask in a new chat"
    }

    private func button(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .tint(jade)
        .foregroundStyle(ink)
    }
}
