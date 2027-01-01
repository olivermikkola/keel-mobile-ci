import SwiftUI
import UniformTypeIdentifiers

private struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// Customize → Back up chats: save everything to one file, or add a file's chats back.
struct BackupView: View {
    @EnvironmentObject private var chat: LocalChat
    @State private var file: ChatBackup.File?
    @State private var saving = false
    @State private var choosing = false
    @State private var working = false
    @State private var opened: ChatBackup?
    @State private var note: String?
    @State private var failed = false

    private var hasHealthChats: Bool { chat.tasks.contains { $0.app == .health && !$0.messages.isEmpty } }
    private var blocked: Bool { working || chat.running || chat.storageUnreadable }

    var body: some View {
        Form { Group {
            Section {
                Button { prepare() } label: { Label("Save a backup", systemImage: "square.and.arrow.down") }
                    .disabled(blocked)
                    .accessibilityIdentifier("saveBackup")
                    .fileExporter(isPresented: $saving, document: file.map { BackupDocument($0.data) }, contentType: .json,
                                  defaultFilename: "Keel backup \(Self.day(Date()))") { finishSaving($0) }
            } footer: {
                Text("Your chats with the photos in them, projects, what Keel remembers and your standing instructions, in one file. Models, sign-ins, connectors, and pictures and videos Keel made are not in it.\(hasHealthChats ? " " + String(localized: "Health chats stay on this \(KeelDevice.name) and are not in it either.") : "")\n\nThe file is not locked: anyone who can open it can read your chats. Keep it somewhere private.")
            }
            Section {
                Button { choosing = true } label: { Label("Restore from a backup", systemImage: "arrow.counterclockwise") }
                    .disabled(blocked)
                    .accessibilityIdentifier("restoreBackup")
                    .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { openFile($0) }
            } footer: {
                Text("Adds the chats that are not on this \(KeelDevice.name). Nothing already here is changed or deleted.")
            }
            if working { Section { ProgressView("Working…") } }
            if let note {
                Section { Text(AppText.local(note)).font(.footnote).foregroundStyle(failed ? Color.orange : Color.secondary).accessibilityIdentifier("backupNote") }
            }
        }.listRowBackground(KeelStyle.surface) }
        .scrollContentBackground(.hidden)
        .background(KeelStyle.background)
        .navigationTitle("Back up chats")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Restore this backup?", isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } }), presenting: opened) { backup in
            Button("Restore") { restore(backup) }
            Button("Cancel", role: .cancel) {}
        } message: { backup in
            Text("From \(backup.createdAt.formatted(date: .long, time: .shortened)). Chats in the file: \(backup.tasks.count). Only restore a file you saved yourself.")
        }
    }

    private static func day(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd"
        return format.string(from: date)
    }

    private func show(_ text: String, failed: Bool = false) { note = text; self.failed = failed }

    private func prepare() {
        working = true; note = nil
        Task {
            defer { working = false }
            do { file = try await chat.makeBackup(); saving = true }
            catch { show(error.localizedDescription, failed: true) }
        }
    }

    private func finishSaving(_ result: Result<URL, Error>) {
        defer { file = nil }
        switch result {
        case .success:
            guard let file else { return }
            var text = file.chats == 1 ? String(localized: "Backup saved with 1 chat.") : String(localized: "Backup saved with \(file.chats) chats.")
            if file.photosLeftOut > 0 { text += " " + (file.photosLeftOut == 1 ? String(localized: "1 photo was missing or did not fit, so not in it.") : String(localized: "\(file.photosLeftOut) photos were missing or did not fit, so not in it.")) }
            if file.healthChatsLeftOut > 0 { text += " " + (file.healthChatsLeftOut == 1 ? String(localized: "1 Health chat was left out and stays only on this \(KeelDevice.name).") : String(localized: "\(file.healthChatsLeftOut) Health chats were left out and stay only on this \(KeelDevice.name).")) }
            show(text)
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled { show("The backup was not saved. Choose another folder and try again.", failed: true) }
        }
    }

    private func openFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else {
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled { show("The file could not be opened.", failed: true) }
            return
        }
        working = true; note = nil
        Task {
            defer { working = false }
            do { opened = try await Task.detached(priority: .userInitiated) { try ChatBackup.read(contentsOf: url) }.value }
            catch { show(error.localizedDescription, failed: true) }
        }
    }

    private func restore(_ backup: ChatBackup) {
        do { show(try chat.restore(backup).summary) }
        catch { show(error.localizedDescription, failed: true) }
    }
}
