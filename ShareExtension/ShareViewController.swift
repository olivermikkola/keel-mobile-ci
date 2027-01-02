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
    @Published private(set) var photos: [String] = []
    @Published private(set) var text: String?
    @Published private(set) var url: String?
    @Published private(set) var file: String?
    private let shareID = UUID()
    var finish: () -> Void = {}

    var hasMovie: Bool { file.map(SharedInbox.isMovieFilename) ?? false }
    var hasSocialLink: Bool { SharedItem(action: .chat, text: text, url: url).socialVideoURL != nil }


    var summary: String {
        var parts: [String] = []
        if !photos.isEmpty { parts.append("\(photos.count) photo\(photos.count == 1 ? "" : "s")") }
        if let url { parts.append(URL(string: url)?.host ?? url) }
        if let file { parts.append(file) }
        if let text, url == nil || !text.contains(url ?? "") { parts.append("“\(text.prefix(80))”") }
        return parts.joined(separator: " · ")
    }

    func load(_ providers: [NSItemProvider]) async {
        guard let root = SharedInbox.root() else {
            state = .failed("Keel's shared folder is missing. Reinstall Keel and try again.")
            return
        }
        let folder = SharedInbox.folder(shareID, in: root)
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                guard !hasMovie else { continue }
                if let file { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file)) }
                let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }.filter { $0.conforms(to: .movie) }
                file = nil
                for type in types {
                    if let movie = await Self.file(provider, type: type, into: folder, movie: true) {
                        file = movie
                        break
                    }
                }
                guard file != nil else {
                    state = .failed("Use an MP4, MOV or M4V clip up to 32 MB.")
                    return
                }
                continue
            }
            if photos.count < SharedInbox.maxPhotos, provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                let imageType = provider.registeredTypeIdentifiers
                    .compactMap { UTType($0) }
                    .first { $0.conforms(to: .image) && $0 != .image } ?? .image
                let index = photos.count + 1
                if let saved = await Self.photo(provider, type: imageType, index: index, avoiding: file, into: folder) {
                    photos.append(saved)
                }
            } else if url == nil, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                      let link = await Self.url(provider), !link.isFileURL {
                if let scheme = link.scheme?.lowercased(), scheme == "http" || scheme == "https" { url = link.absoluteString }
            } else if file == nil, let type = provider.registeredTypeIdentifiers.compactMap({ UTType($0) })
                        .first(where: { $0.conforms(to: .commaSeparatedText) }) {
                file = await Self.file(provider, type: type, into: folder)
            } else if file == nil, provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                file = await Self.fileURL(provider, into: folder)
            } else if file == nil, provider.hasItemConformingToTypeIdentifier(UTType.data.identifier),
                      !provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                file = await Self.file(provider, type: .data, into: folder)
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
        var item = SharedItem(id: shareID, action: action, text: text, url: url)
        do {
            _ = try SharedInbox.prepare(item.id, in: root)
            item.photos = photos
            if let file { item.files.append(file) }
            try SharedInbox.save(item, in: root)
            state = .saved
        } catch {
            SharedInbox.remove(item.id, in: root)
            state = .failed("Keel could not save this: \(error.localizedDescription)")
        }
    }

    /// Streams a shared photo straight to disk via `loadFileRepresentation` so
    /// 6 large photos never sit in extension RAM simultaneously (~120 MB limit).
    private static func photo(_ provider: NSItemProvider, type: UTType, index: Int,
                              avoiding existingFile: String?, into folder: URL) async -> String? {
        let baseName = "photo-\(index)"
        return await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                guard let url else { continuation.resume(returning: nil); return }
                let ext = url.pathExtension.isEmpty ? (type.preferredFilenameExtension ?? "jpg") : url.pathExtension
                var candidate = "\(baseName).\(ext)"
                if let existingFile, candidate.caseInsensitiveCompare(existingFile) == .orderedSame {
                    candidate = "shared-" + candidate
                }
                continuation.resume(returning: stage(url, suggested: candidate, type: type, into: folder, movie: false))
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

    func close() {
        if state != .saved, let root = SharedInbox.root() {
            SharedInbox.remove(shareID, in: root)
        }
        finish()
    }

    private static func file(_ provider: NSItemProvider, type: UTType, into folder: URL,
                             movie: Bool = false) async -> String? {
        let suggested = provider.suggestedName
        return await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                // The provider deletes its copy as soon as this callback returns.
                continuation.resume(returning: url.flatMap {
                    stage($0, suggested: suggested, type: type, into: folder, movie: movie)
                })
            }
        }
    }

    private static func fileURL(_ provider: NSItemProvider, into folder: URL) async -> String? {
        return await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url = item as? URL
                continuation.resume(returning: url.flatMap {
                    stage($0, suggested: nil, type: .data, into: folder, movie: false)
                })
            }
        }
    }

    nonisolated private static func stage(_ url: URL, suggested: String?, type: UTType, into folder: URL,
                                          movie: Bool) -> String? {
        guard url.isFileURL else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
              values.isSymbolicLink != true, let size = values.fileSize, (1...SharedInbox.maxFileBytes).contains(size) else { return nil }

        var name = ((suggested?.isEmpty == false ? suggested : nil) ?? url.lastPathComponent) as NSString
        name = name.lastPathComponent as NSString
        let ext = url.pathExtension.isEmpty ? type.preferredFilenameExtension : url.pathExtension
        if let ext, name.pathExtension.caseInsensitiveCompare(ext) != .orderedSame {
            name = "\(name).\(ext)" as NSString
        }
        let filename = name as String
        guard !["", ".", "..", "share.json"].contains(filename.lowercased()),
              !movie || SharedInbox.isMovieFilename(filename) else { return nil }

        let destination = folder.appendingPathComponent(filename)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: destination)
        } catch { return nil }
        do {
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                                  ofItemAtPath: destination.path)
            return filename
        } catch {
            try? FileManager.default.removeItem(at: destination)
            return nil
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
                    button("Done", "checkmark") { model.close() }
                case .ready:
                    Text(model.summary).font(.headline).lineLimit(3)
                    Text(model.hasSocialLink && !model.hasMovie
                         ? "This app shared a link. To use the footage, share the saved video from Photos or Files."
                         : "This saves a copy on your device for when you open Keel.")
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
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.close() } }
                }
            }
        }
    }

    private var chatLabel: String {
        if model.hasMovie { return "Save clip to Keel" }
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
