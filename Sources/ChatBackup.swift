import Foundation
#if canImport(KeelHarness)
import KeelHarness
#endif

/// One file with the user's chats, attached photos, projects, remembered facts
/// and standing instructions. Models, sign-ins, connectors and the pictures and
/// videos Keel made are left out. So are Health chats: the file is easily saved to
/// iCloud Drive, where Apple does not allow health data (App Review 5.1.3). The file is plain JSON, not encrypted.
///
/// A backup file is outside input: every part is checked on the way in, and it
/// brings no permission with it (no connectors, no publish record).
struct ChatBackup {
    static let formatName = "keel-mobile-backup"
    static let version = 1
    /// Raw bytes of all photos together. Newest chats get theirs first.
    static let maxPhotoBytes = 50 * 1024 * 1024
    /// The whole file. It is read into memory, so this stays well under what iOS allows an app.
    static let maxFileBytes = 120 * 1024 * 1024

    enum Problem: LocalizedError, Equatable {
        case busy, empty, onlyHealth, tooLarge, notABackup, newer, notSaved
        var errorDescription: String? {
            switch self {
            case .busy: return "Wait for the current reply to finish."
            case .empty: return "There is nothing to back up yet."
            case .onlyHealth: return "There are only Health chats here. They stay on this device and are never put in a backup."
            case .tooLarge: return "This backup is larger than \(ChatBackup.maxFileBytes / 1_048_576) MB, which is more than Keel can open."
            case .notABackup: return "This file is not a Keel backup, or it is damaged."
            case .newer: return "This backup was made by a newer version of Keel. Update Keel, then try again."
            case .notSaved: return "The backup could not be saved on this device. Nothing was added. Check the free storage and try again."
            }
        }
    }

    /// A finished backup, ready to save.
    struct File {
        let data: Data
        let chats: Int
        /// Photos that were not found or did not fit.
        let photosLeftOut: Int
        let healthChatsLeftOut: Int
    }

    struct Restored: Equatable {
        var chats = 0
        var alreadyHere = 0
        var noRoom = 0
        var unreadable = 0
        var projects = 0
        var facts = 0
        var instructions = false
        /// The chats were added, but memory or instructions could not be saved.
        var settingsFailed = false

        var summary: String {
            func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
            var added: [String] = []
            if chats > 0 { added.append(count(chats, "chat", "chats")) }
            if projects > 0 { added.append(count(projects, "project", "projects")) }
            if facts > 0 { added.append(count(facts, "remembered fact", "remembered facts")) }
            if instructions { added.append("your standing instructions") }
            var lines = [added.isEmpty ? "Nothing new to add." : "Added " + added.joined(separator: ", ") + "."]
            if alreadyHere > 0 { lines.append(count(alreadyHere, "chat was", "chats were") + " already here and not changed.") }
            if noRoom > 0 { lines.append(count(noRoom, "chat", "chats") + " did not fit: Keel keeps up to \(ChatBackup.maxChats). Delete some and restore again.") }
            if unreadable > 0 { lines.append(count(unreadable, "chat", "chats") + " in the file could not be read.") }
            if settingsFailed { lines.append("Memory or instructions could not be saved. Restore again to retry.") }
            return lines.joined(separator: " ")
        }
    }

    /// What a restore will add to this device.
    struct Plan {
        var tasks: [SavedTask] = []
        var projects: [ChatProject] = []
        var photos: [UUID: Data] = [:]
        var memory: UserMemory
        var instructions: String?
        var restored = Restored()
    }

    static let maxChats = 200

    let createdAt: Date
    /// Checked chats, newest first.
    let tasks: [SavedTask]
    let projects: [ChatProject]
    let facts: [UserMemory.Fact]
    let instructions: String
    let photos: [UUID: Data]
    let unreadable: Int

    // MARK: The file

    /// One bad entry must not cost the user the rest of the file.
    private struct Lossy<Value: Codable>: Codable {
        let value: Value?
        init(_ value: Value) { self.value = value }
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
        func encode(to encoder: Encoder) throws { try value?.encode(to: encoder) }
    }
    private struct Header: Decodable { let format: String; let version: Int }
    private struct Contents: Codable {
        var format = ChatBackup.formatName
        var version = ChatBackup.version
        let createdAt: Date
        let tasks: [Lossy<SavedTask>]
        let projects: [Lossy<ChatProject>]
        let facts: [Lossy<UserMemory.Fact>]
        let instructions: String
        let photos: [String: Data]
    }

    static func make(tasks: [SavedTask], projects: [ChatProject], facts: [UserMemory.Fact], instructions: String,
                     now: Date = Date(), photo: (UUID) -> Data?) throws -> File {
        let used = tasks.filter { !$0.messages.isEmpty }
        let chats = used.filter { $0.app != .health }.sorted { $0.updatedAt > $1.updatedAt }
        let healthChats = used.count - chats.count
        guard !chats.isEmpty || !projects.isEmpty || !facts.isEmpty || !instructions.isEmpty else {
            throw healthChats > 0 ? Problem.onlyHealth : Problem.empty
        }
        var photos: [String: Data] = [:]
        var bytes = 0, leftOut = 0
        for id in chats.flatMap(\.messages).flatMap({ $0.attachments ?? [] }).compactMap(\.imageID) where photos[id.uuidString] == nil {
            guard let data = photo(id), isPhoto(data), bytes + data.count <= maxPhotoBytes else { leftOut += 1; continue }
            photos[id.uuidString] = data; bytes += data.count
        }
        let contents = Contents(createdAt: now, tasks: chats.map { Lossy(withoutPermissions($0)) }, projects: projects.map(Lossy.init),
                                facts: facts.map(Lossy.init), instructions: instructions, photos: photos)
        let data = try JSONEncoder().encode(contents)
        // Never hand over a file that a restore would refuse.
        guard data.count <= maxFileBytes else { throw Problem.tooLarge }
        return File(data: data, chats: chats.count, photosLeftOut: leftOut, healthChatsLeftOut: healthChats)
    }

    static func read(contentsOf url: URL) throws -> ChatBackup {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw Problem.notABackup }
        guard size <= maxFileBytes else { throw Problem.tooLarge }
        guard let data = try? Data(contentsOf: url) else { throw Problem.notABackup }
        return try ChatBackup(data)
    }

    init(_ data: Data) throws {
        guard data.count <= Self.maxFileBytes else { throw Problem.tooLarge }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data), header.format == Self.formatName else { throw Problem.notABackup }
        guard header.version <= Self.version else { throw Problem.newer }
        guard let contents = try? decoder.decode(Contents.self, from: data) else { throw Problem.notABackup }

        var photos: [UUID: Data] = [:]
        for (key, data) in contents.photos {
            if let id = UUID(uuidString: key), Self.isPhoto(data) { photos[id] = data }
        }
        var tasks: [SavedTask] = []
        var seen = Set<UUID>()
        for entry in contents.tasks {
            guard var task = entry.value, !task.messages.isEmpty, seen.insert(task.id).inserted else { continue }
            task = Self.withoutPermissions(task)
            task.markInterrupted()
            Self.removeMissingMedia(from: &task, photos: photos)
            guard task.isValid else { continue }
            tasks.append(task)
        }
        createdAt = contents.createdAt
        self.tasks = tasks.sorted { $0.updatedAt > $1.updatedAt }
        unreadable = contents.tasks.count - tasks.count
        // Rebuilt through the same checks as a project made by hand.
        projects = contents.projects.compactMap(\.value).compactMap {
            try? ChatProject(id: $0.id, name: $0.name, instructions: $0.instructions, files: $0.files, createdAt: $0.createdAt)
        }
        facts = contents.facts.compactMap(\.value)
        instructions = CustomInstructions.sanitize(contents.instructions)
        self.photos = photos
    }

    // MARK: Merging

    func plan(tasks current: [SavedTask], projects currentProjects: [ChatProject], memory: UserMemory, instructions currentInstructions: String) -> Plan {
        var plan = Plan(memory: memory)
        plan.restored.unreadable = unreadable

        var projectIDs = Set(currentProjects.map(\.id))
        for project in projects where currentProjects.count + plan.projects.count < ChatProject.maxProjects {
            if projectIDs.insert(project.id).inserted { plan.projects.append(project) }
        }
        plan.restored.projects = plan.projects.count

        let here = Set(current.map(\.id))
        for var task in tasks {
            if here.contains(task.id) { plan.restored.alreadyHere += 1; continue }
            guard current.count + plan.tasks.count < Self.maxChats else { plan.restored.noRoom += 1; continue }
            if let id = task.projectID, !projectIDs.contains(id) { task.projectID = nil }
            for id in task.messages.flatMap({ $0.attachments ?? [] }).compactMap(\.imageID) { plan.photos[id] = photos[id] }
            plan.tasks.append(task)
        }
        plan.restored.chats = plan.tasks.count

        for fact in facts where (try? plan.memory.add(fact.text, at: fact.savedAt)) != nil { plan.restored.facts += 1 }
        if currentInstructions.isEmpty, !instructions.isEmpty {
            plan.instructions = instructions
            plan.restored.instructions = true
        }
        return plan
    }

    // MARK: Checks

    private static func isPhoto(_ data: Data) -> Bool {
        data.count <= AttachmentLimits.maxImageBytes && data.starts(with: [0xFF, 0xD8, 0xFF])
    }

    private static func withoutPermissions(_ task: SavedTask) -> SavedTask {
        var task = task
        task.publish = nil
        task.enabledConnectorIDs = nil
        return task
    }

    /// Files the backup does not carry. A message that still named a missing
    /// photo would make every later reply in that chat fail.
    private static func removeMissingMedia(from task: inout SavedTask, photos: [UUID: Data]) {
        for index in task.messages.indices {
            task.messages[index].image = nil
            task.messages[index].video = nil
            if let card = task.messages[index].visualCard, !card.isRenderable {
                task.messages[index].visualCard = nil
            }
            guard let attachments = task.messages[index].attachments else { continue }
            let kept = attachments.filter { $0.imageID.map { photos[$0] != nil } ?? true }
            guard kept.count < attachments.count else { continue }
            task.messages[index].attachments = kept.isEmpty ? nil : kept
            let note = "(A photo in this message was not in the backup.)"
            task.messages[index].text += task.messages[index].text.isEmpty ? note : "\n\n" + note
        }
    }
}
